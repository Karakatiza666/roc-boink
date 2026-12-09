app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
	ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.7/EBNZjRmQ5PZiJAE5UMUFePtQFdb1FnsQX1qagVuiCwM9.tar.zst",
}

import core.App
import core.Io
import core.Ctx
import core.View
import html.Html exposing [el, text_of]
import pf.Task
import pf.WebSocket
import ws.Ws

# tests/dvui/apps/wsprobe.roc with an html view (tests/blitz/real,
# milestone M4); the task logic is the
# DVUI app's, unchanged.

# Every WebSocket kind on the real host (phase 13, `zig build dvui-test-real`), in tool
# mode against servers.py's echo (ws:// or wss://, the first argument): a protocol, text
# and binary round trips, `receive_within!` timing out, a canceled `receive!` that loses
# nothing, `buffered_amount!`, Pings and Pongs, the limits (control frames, close codes,
# `max_message`), our `close!` and what follows it, a refused upgrade, and a connection
# whose scope ends (the server sees 1001). Each step prints one line.
Model : { base : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { base: args.split_on("\n").first() ?? "" }

show : Ws.Message -> Str
show = |m|
	match m {
		Text(t) => "text ${t}"
		Binary(b) => "binary ${Str.inspect(b)}"
	}

main! : Io(Model) => Try({}, [Canceled])
main! = |io| {
	base = io.read!(|m| m.base)
	match probe!(io, base) {
		Ok({}) => io.print!("done")
		Err(e) => io.print!("error ${Str.inspect(e)}")
	}
	io.exit!(0)
	Ok({})
}

probe! : Io(Model), Str => Try({}, _)
probe! = |io, base| {
	opened = WebSocket.connect!(io, { url: "${base}/echo", protocols: ["x", "chat"] })?
	conn = opened.conn
	io.print!("protocol ${opened.protocol}")
	_ = conn.send!(Text("a"))?
	_ = conn.send!(Binary([1, 2, 3]))?
	(_, m1) = conn.receive!()?
	io.print!(show(m1))
	(_, m2) = conn.receive!()?
	io.print!(show(m2))
	(_, r) = conn.receive_within!(50)?
	match r {
		TimedOut => io.print!("receive_within: timed out")
		Message(m) => io.print!("receive_within: ${show(m)}")
	}
	# A receive canceled by a timeout loses nothing: the next one gets the echo.
	t = Task.timeout!(
		io,
		30,
		|_c|
			match conn.receive!() {
				Ok((_, m)) => Ok(m)
				Err(Canceled) => Err(Canceled)
				Err(e) => Err(Ws(Str.inspect(e)))
			},
	)
	io.print!("canceled receive: ${Str.inspect(t.map_ok(show))}")
	_ = conn.send!(Text("late"))?
	(_, m3) = conn.receive!()?
	io.print!(show(m3))
	n = conn.buffered_amount!()?
	io.print!("buffered ${n.to_str()}")
	_ = conn.ping!([9])?
	_ = conn.pong!([1])?
	io.print!("ping and pong ok")
	io.print!("long ping: ${Str.inspect(conn.ping!(List.repeat(0, 126)).map_ok(|_| {}))}")
	io.print!("close 1005: ${Str.inspect(conn.close!(1005, "").map_ok(|_| {}))}")
	_ = conn.close!(1000, "done")?
	io.print!("after close: ${Str.inspect(conn.receive!().map_ok(|_| {}))}")
	io.print!("send after close: ${Str.inspect(conn.send!(Text("x")).map_ok(|_| {}))}")
	small = WebSocket.connect!(io, { url: "${base}/echo", max_message: 10 })?
	io.print!("too large: ${Str.inspect(small.conn.send!(Text("eleven byte")).map_ok(|_| {}))}")
	refused = WebSocket.connect!(io, { url: "${base}/refuse" })
	io.print!("refused: ${Str.inspect(refused.map_ok(|_| {}))}")
	# A connection owned by a scope: closed (1001) when the scope returns.
	Task.scope!(
		io,
		|s| {
			_ = WebSocket.connect!(s, { url: "${base}/echo" })
			{}
		},
	)
	io.print!("scope ended")
	Ok({})
}

view : View(Model)
view = el("main", [], [Html.task("main", main!)])
