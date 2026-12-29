import ws.Ws
import core.Io
import Host

## roc-websocket on the desktop platform. The host owns the wire: TCP, TLS,
## the opening handshake, frames, masking, Pong answers, keepalive Pings, the
## closing handshake, and a bounded inbound queue of whole messages, all on
## one IO thread per connection. A connection is a handle; every call returns
## it unchanged.
##
## A connection belongs to the **current scope** of the task that opened it
## (the task body, or the innermost `Task.scope!`), and closes (1001) when
## that scope ends. Recommended shape: one `Task.scope!` per connection,
## holding its `spawn!` helpers and its `defer!`. `receive!` and
## `receive_within!` wait, so they run in a task; the other calls never wait
## and also work in handlers, but prefer a socket task that sends what the
## model asks for (`Io.when!`) over a handle stored in the model: a stored
## handle goes stale when its owner ends.
WebSocket :: [].{

	Conn :: { id : U64 }.{
		send! : WebSocket.Conn, Ws.Message => Try(WebSocket.Conn, WebSocket.Error)
		send! = |conn, msg|
			match msg {
				Text(t) => done(conn, Host.ws!(21, conn.id, 0, t.to_utf8()))
				Binary(b) => done(conn, Host.ws!(22, conn.id, 0, b))
			}

		receive! : WebSocket.Conn => Try((WebSocket.Conn, Ws.Message), WebSocket.Error)
		receive! = |conn| {
			r = Host.ws!(23, conn.id, 0, [])
			_ = check(r)?
			Ok((conn, message(r)))
		}

		close! : WebSocket.Conn, U16, Str => Try(WebSocket.Conn, WebSocket.Error)
		close! = |conn, code, reason| done(conn, Host.ws!(25, conn.id, code.to_u64(), reason.to_utf8()))

		receive_within! : WebSocket.Conn, U64 => Try((WebSocket.Conn, [Message(Ws.Message), TimedOut]), WebSocket.Error)
		receive_within! = |conn, ms| {
			r = Host.ws!(24, conn.id, ms, [])
			if r.status == 7 {
				Ok((conn, TimedOut))
			} else {
				_ = check(r)?
				Ok((conn, Message(message(r))))
			}
		}

		ping! : WebSocket.Conn, List(U8) => Try(WebSocket.Conn, WebSocket.Error)
		ping! = |conn, payload| done(conn, Host.ws!(26, conn.id, 0, payload))

		pong! : WebSocket.Conn, List(U8) => Try(WebSocket.Conn, WebSocket.Error)
		pong! = |conn, payload| done(conn, Host.ws!(27, conn.id, 0, payload))

		buffered_amount! : WebSocket.Conn => Try(U64, WebSocket.Error)
		buffered_amount! = |conn| {
			r = Host.ws!(28, conn.id, 0, [])
			_ = check(r)?
			Ok(r.num)
		}
	}

	## The platform's tags. `Canceled`: the task that waited was canceled (a
	## message that arrives stays queued for the next `receive!`: nothing is lost).
	Errors : [Canceled, Refused(Str), Network(Str), TooLarge(U64), InvalidClose(Str), ControlTooLong(U64)]

	# The tags of `Errors`, written out: with that alias as the argument, Roc from 12-25 on says that a
	# `match` on all of them is not exhaustive (roc-lang/roc issue 15023).
	Error : Ws.Error([Canceled, Refused(Str), Network(Str), TooLarge(U64), InvalidClose(Str), ControlTooLong(U64)])

	## Everything this platform offers, as roc-websocket feature records.
	Ops : Ws.Core(WebSocket.Conn, WebSocket.Errors, Ws.ReceiveWithin(WebSocket.Conn, WebSocket.Errors, Ws.Ping(WebSocket.Conn, WebSocket.Errors, Ws.Pong(WebSocket.Conn, WebSocket.Errors, Ws.Buffered(WebSocket.Conn, WebSocket.Errors, {})))))

	ops : WebSocket.Ops
	ops = {
		send!: |c, m| c.send!(m),
		receive!: |c| c.receive!(),
		close!: |c, code, why| c.close!(code, why),
		receive_within!: |c, ms| c.receive_within!(ms),
		ping!: |c, p| c.ping!(p),
		pong!: |c, p| c.pong!(p),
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
		headers = Str.join_with((req.?headers ?? []).map(|(n, v)| "${n}\t${v}"), "\n")
		r = Host.ws!(20, 0, req.?max_message ?? 16_777_216, "${req.url}\n${protocols}\n${headers}".to_utf8())
		_ = check(r)?
		Ok({ conn: { id: r.num }, protocol: r.text, extensions: Reported([]) })
	}

	## `Ws.Connect` for generic code.
	connector : Io(s) -> Ws.Connect(WebSocket.Conn, WebSocket.Errors, {})
	connector = |io| { connect!: |req| WebSocket.connect!(io, req) }
}

# The common result decoding of the host op.
check : { status : U16, num : U64, text : Str, body : List(U8) } -> Try({}, WebSocket.Error)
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

done : WebSocket.Conn, { status : U16, num : U64, text : Str, body : List(U8) } -> Try(WebSocket.Conn, WebSocket.Error)
done = |conn, r| check(r).map_ok(|_| conn)

message : { status : U16, num : U64, text : Str, body : List(U8) } -> Ws.Message
message = |r| if (r.num == 1) Text(r.text) else Binary(r.body)

expect {
	r = |status, num, text, body| { status, num, text, body }
	ok = check(r(200, 0, "", [])) == Ok({})
	closed = check(r(3, 4001, "bye", [1, 0])) == Err(Closed({ code: 4001, reason: "bye", clean: Bool.True, by: Peer }))
	unclean = check(r(3, 1006, "", [0, 2])) == Err(Closed({ code: 1006, reason: "", clean: Bool.False, by: Transport }))
	ok and closed and unclean and check(r(2, 0, "", [])) == Err(Canceled) and check(r(6, 9, "", [])) == Err(TooLarge(9)) and check(r(0, 0, "dns", [])) == Err(Network("dns"))
}

expect message({ status: 200, num: 1, text: "hi", body: [] }) == Text("hi") and message({ status: 200, num: 2, text: "", body: [7] }) == Binary([7])
