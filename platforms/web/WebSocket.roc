import ws.Ws
import core.Io
import Host

## roc-websocket on the web platform, over the browser's `WebSocket`. The same
## API as the desktop's `pf.WebSocket`, so app code compiles for both. The
## browser owns the wire (the handshake, frames, Pong answers, the closing
## handshake); the runtime keeps a queue of whole messages per connection.
## A connection is a handle; every call returns it unchanged.
##
## A connection belongs to the **current scope** of the task that opened it
## (the task body, or the innermost `Task.scope!`), and closes when that scope
## ends. Recommended shape: one `Task.scope!` per connection, holding its
## `spawn!` helpers and its `defer!`. `receive!` and `receive_within!` wait, so
## they run in a task; the other calls never wait and also work in handlers.
##
## What the browser cannot do (docs/gpu/DESIGN.md, phase 18 part 2):
## - no `ping!` or `pong!` (the browser answers the server's Pings itself):
##   both give `Network("not in a browser: ping")`, and `ops` has no `Ping` or
##   `Pong` fields;
## - `close!` takes only 1000 or 3000 to 4999 (else `InvalidClose`), and the
##   close at the end of a scope is 1000 with the reason "scope ended" (the
##   desktop's 1001 is not allowed to page scripts);
## - `connect!` sends no extra `headers`; a failed connect is
##   `Network("connect failed")` (the browser gives no reason, so never `Refused`);
## - a relative URL (`/ws/chat`) is resolved against the page, `http(s):` as `ws(s):`.
WebSocket :: [].{

	Conn :: { id : U64 }.{
		send! : WebSocket.Conn, Ws.Message => Try(WebSocket.Conn, WebSocket.Error)
		send! = |conn, msg|
			match msg {
				Text(t) => done(conn, op!(21, conn.id, t, []))
				Binary(b) => done(conn, op!(22, conn.id, "", b))
			}

		receive! : WebSocket.Conn => Try((WebSocket.Conn, Ws.Message), WebSocket.Error)
		receive! = |conn| {
			r = op!(23, conn.id, "", [])
			_ = check(r)?
			Ok((conn, message(r)))
		}

		close! : WebSocket.Conn, U16, Str => Try(WebSocket.Conn, WebSocket.Error)
		close! = |conn, code, reason| done(conn, op!(25, conn.id, code.to_str(), reason.to_utf8()))

		receive_within! : WebSocket.Conn, U64 => Try((WebSocket.Conn, [Message(Ws.Message), TimedOut]), WebSocket.Error)
		receive_within! = |conn, ms| {
			r = op!(24, conn.id, ms.to_str(), [])
			if r.status == 7 {
				Ok((conn, TimedOut))
			} else {
				_ = check(r)?
				Ok((conn, Message(message(r))))
			}
		}

		## Not in a browser: `Network("not in a browser: ping")`.
		ping! : WebSocket.Conn, List(U8) => Try(WebSocket.Conn, WebSocket.Error)
		ping! = |_conn, _payload| Err(Network("not in a browser: ping"))

		## Not in a browser: `Network("not in a browser: pong")`.
		pong! : WebSocket.Conn, List(U8) => Try(WebSocket.Conn, WebSocket.Error)
		pong! = |_conn, _payload| Err(Network("not in a browser: pong"))

		buffered_amount! : WebSocket.Conn => Try(U64, WebSocket.Error)
		buffered_amount! = |conn| {
			r = op!(28, conn.id, "", [])
			_ = check(r)?
			Ok(r.num)
		}
	}

	## The platform's tags, as on the desktop. `Canceled`: the task that waited was
	## canceled (a message that arrives stays queued for the next `receive!`).
	Errors : [Canceled, Refused(Str), Network(Str), TooLarge(U64), InvalidClose(Str), ControlTooLong(U64)]

	# The tags of `Errors`, written out: with that alias as the argument, Roc from 12-25 on says that a
	# `match` on all of them is not exhaustive (roc-lang/roc issue 15023).
	Error : Ws.Error([Canceled, Refused(Str), Network(Str), TooLarge(U64), InvalidClose(Str), ControlTooLong(U64)])

	## Everything this platform offers, as roc-websocket feature records (no
	## `Ping` or `Pong`: the browser does not offer them).
	Ops : Ws.Core(WebSocket.Conn, WebSocket.Errors, Ws.ReceiveWithin(WebSocket.Conn, WebSocket.Errors, Ws.Buffered(WebSocket.Conn, WebSocket.Errors, {})))

	ops : WebSocket.Ops
	ops = {
		send!: |c, m| c.send!(m),
		receive!: |c| c.receive!(),
		close!: |c, code, why| c.close!(code, why),
		receive_within!: |c, ms| c.receive_within!(ms),
		buffered_amount!: |c| c.buffered_amount!(),
	}

	## Open a connection, owned by the current scope of the running task. Refused
	## when `io` was narrowed by `Io.restrict` without `net`.
	connect! : Io(s), Ws.ConnectRequest => Try(Ws.Opened(WebSocket.Conn), WebSocket.Error)
	connect! = |io, req| {
		# Kind 19 is the network probe: an `Io.restrict` without `net` denies it.
		probe = io.op!(19, 0, "", [])
		if probe.status != 200 {
			return Err(Refused(probe.text))
		}
		protocols = Str.join_with(req.?protocols ?? [], ",")
		r = io.op!(20, req.?max_message ?? 16_777_216, "${req.url}\n${protocols}", [])
		_ = check(r)?
		Ok({ conn: { id: r.num }, protocol: r.text, extensions: NotReported })
	}

	## `Ws.Connect` for generic code.
	connector : Io(s) -> Ws.Connect(WebSocket.Conn, WebSocket.Errors, {})
	connector = |io| { connect!: |req| WebSocket.connect!(io, req) }
}

Answer : { status : U16, num : U64, text : Str, body : List(U8) }

# A WebSocket operation of the runtime (`Io.call!` kind k is wait kind 100 + k):
# connection `id`, text `a`, bytes `c`. It answers as `Io.of_task` unpacks.
op! : U32, U64, Str, List(U8) => Answer
op! = |kind, id, a, c| unpack(Host.wait!(100 + kind, id, a, "", c))

# The answer body: the bytes, the text, `num` (8 bytes) and the text length (4
# bytes), little endian (core `Io`, `unpack`).
unpack : { status : U16, body : List(U8) } -> Answer
unpack = |r| {
	n = r.body.len()
	if n < 12 {
		{ status: r.status, num: 0, text: "", body: r.body }
	} else {
		len = le(r.body.sublist({ start: n - 4, len: 4 }))
		start = n - 12 - len
		{
			status: r.status,
			num: le(r.body.sublist({ start: n - 12, len: 8 })),
			text: Str.from_utf8_lossy(r.body.sublist({ start, len })),
			body: r.body.take_first(start),
		}
	}
}

le : List(U8) -> U64
le = |bytes| bytes.rev().fold(0, |acc, b| acc * 256 + b.to_u64())

# The common result decoding of the runtime's answer (as the desktop's).
check : Answer -> Try({}, WebSocket.Error)
check = |r|
	match r.status {
		200 => Ok({})
		2 => Err(Canceled)
		3 => Err(Closed({ code: r.num.to_u16_wrap(), reason: r.text, clean: r.body.get(0) == Ok(1), by: by_of(r.body) }))
		4 => Err(Closing)
		5 => Err(Refused(r.text))
		6 => Err(TooLarge(r.num))
		8 => Err(InvalidClose(r.text))
		9 => Err(ControlTooLong(r.num))
		_ => Err(Network(r.text))
	}

by_of : List(U8) -> [Peer, Us, Transport]
by_of = |b|
	match b.get(1) {
		Ok(0) => Peer
		Ok(1) => Us
		_ => Transport
	}

done : WebSocket.Conn, Answer -> Try(WebSocket.Conn, WebSocket.Error)
done = |conn, r| check(r).map_ok(|_| conn)

message : Answer -> Ws.Message
message = |r| if (r.num == 1) Text(r.text) else Binary(r.body)

expect {
	r = |status, num, text, body| { status, num, text, body }
	ok = check(r(200, 0, "", [])) == Ok({})
	closed = check(r(3, 4001, "bye", [1, 0])) == Err(Closed({ code: 4001, reason: "bye", clean: Bool.True, by: Peer }))
	unclean = check(r(3, 1006, "", [0, 2])) == Err(Closed({ code: 1006, reason: "", clean: Bool.False, by: Transport }))
	ok and closed and unclean and check(r(2, 0, "", [])) == Err(Canceled) and check(r(8, 0, "x", [])) == Err(InvalidClose("x")) and check(r(0, 0, "dns", [])) == Err(Network("dns"))
}

expect message({ status: 200, num: 1, text: "hi", body: [] }) == Text("hi") and message({ status: 200, num: 2, text: "", body: [7] }) == Binary([7])

expect {
	a = unpack({ status: 200, body: [7, 104, 105, 5, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0] })
	a.num == 5 and a.text == "hi" and a.body == [7]
}
