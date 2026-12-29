import ws.Ws
import core.Io

## `pf.WebSocket` of the spec platform: the web platform's API
## (platforms/web/WebSocket.roc), so an app compiles unchanged. The native
## runner has no network: `connect!` fails with `Network("no WebSocket in
## native specs")`, after the `Io.restrict` probe as on the web.
WebSocket :: [].{

	Conn :: { id : U64 }.{
		send! : WebSocket.Conn, Ws.Message => Try(WebSocket.Conn, WebSocket.Error)
		send! = |_conn, _msg| Err(Network(no_net))

		receive! : WebSocket.Conn => Try((WebSocket.Conn, Ws.Message), WebSocket.Error)
		receive! = |_conn| Err(Network(no_net))

		close! : WebSocket.Conn, U16, Str => Try(WebSocket.Conn, WebSocket.Error)
		close! = |_conn, _code, _reason| Err(Network(no_net))

		receive_within! : WebSocket.Conn, U64 => Try((WebSocket.Conn, [Message(Ws.Message), TimedOut]), WebSocket.Error)
		receive_within! = |_conn, _ms| Err(Network(no_net))

		ping! : WebSocket.Conn, List(U8) => Try(WebSocket.Conn, WebSocket.Error)
		ping! = |_conn, _payload| Err(Network("not in a browser: ping"))

		pong! : WebSocket.Conn, List(U8) => Try(WebSocket.Conn, WebSocket.Error)
		pong! = |_conn, _payload| Err(Network("not in a browser: pong"))

		buffered_amount! : WebSocket.Conn => Try(U64, WebSocket.Error)
		buffered_amount! = |_conn| Err(Network(no_net))
	}

	Errors : [Canceled, Refused(Str), Network(Str), TooLarge(U64), InvalidClose(Str), ControlTooLong(U64)]

	# The tags of `Errors`, written out: with that alias as the argument, Roc from 12-25 on says that a
	# `match` on all of them is not exhaustive (roc-lang/roc issue 15023).
	Error : Ws.Error([Canceled, Refused(Str), Network(Str), TooLarge(U64), InvalidClose(Str), ControlTooLong(U64)])

	Ops : Ws.Core(WebSocket.Conn, WebSocket.Errors, Ws.ReceiveWithin(WebSocket.Conn, WebSocket.Errors, Ws.Buffered(WebSocket.Conn, WebSocket.Errors, {})))

	ops : WebSocket.Ops
	ops = {
		send!: |c, m| c.send!(m),
		receive!: |c| c.receive!(),
		close!: |c, code, why| c.close!(code, why),
		receive_within!: |c, ms| c.receive_within!(ms),
		buffered_amount!: |c| c.buffered_amount!(),
	}

	connect! : Io(s), Ws.ConnectRequest => Try(Ws.Opened(WebSocket.Conn), WebSocket.Error)
	connect! = |io, _req| {
		probe = io.op!(19, 0, "", [])
		if probe.status != 200 {
			return Err(Refused(probe.text))
		}
		Err(Network(no_net))
	}

	connector : Io(s) -> Ws.Connect(WebSocket.Conn, WebSocket.Errors, {})
	connector = |io| { connect!: |req| WebSocket.connect!(io, req) }
}

no_net : Str
no_net = "no WebSocket in native specs"
