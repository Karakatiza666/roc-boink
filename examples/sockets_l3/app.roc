app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, on_click_run, on_click_with, show, text, text_of]
import core.View
import core.Attr
import core.Ctx
import core.Io
import pf.Task
import pf.WebSocket

# WebSockets on the web (docs/gpu/DESIGN.md 4.5, phase 18 part 2): `pf.WebSocket`
# over the browser's, with the desktop's API. Each button runs one case and
# writes what it saw; examples/sockets_l3/specs/sockets.scm checks it (the open sockets:
# tests/e2e/sockets_l3_test.roc). The dev server
# (platforms/web/www/serve.mjs) has /ws/echo: each message comes back,
# "close CODE REASON" makes the server close, "big N" sends N bytes.
Link : [Offline, Online(WebSocket.Conn)]

Model : {
	steps : List(Str),
	open : Bool,
	panel : Str,
	echoes : List(Str),
	link : Link,
	scoped : Str,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { steps: [], open: Bool.False, panel: "", echoes: [], link: Offline, scoped: "" }

step! : Io(Model), Str => {}
step! = |io, s| io.write!(|m| { ..m, steps: m.steps.append(s) })

show_err : WebSocket.Error -> Str
show_err = |e|
	match e {
		Closed({ code, reason, clean, by }) => "closed ${code.to_str()} ${reason} ${if (clean) "clean" else "unclean"} ${Str.inspect(by)}"
		Closing => "closing"
		Canceled => "canceled"
		Refused(why) => "refused ${why}"
		Network(why) => "network ${why}"
		TooLarge(n) => "too large ${n.to_str()}"
		InvalidClose(_) => "invalid close"
		ControlTooLong(n) => "control too long ${n.to_str()}"
	}

send_receive! = |conn, msg| {
	c = conn.send!(msg)?
	c.receive!()
}

# ---- the whole interface against the echo route, one step after another.

echo! : Io(Model) => Try({}, [Canceled])
echo! = |io| {
	opened =
		match WebSocket.connect!(io, { url: "/ws/echo?who=echo" }) {
			Ok(o) => o
			Err(e) => {
				step!(io, "connect: ${show_err(e)}")
				return Ok({})
			}
		}
	conn = opened.conn
	step!(io, "open")
	r1 = send_receive!(conn, Text("hi"))
	step!(
		io,
		match r1 {
			Ok((_, Text(t))) => "text ${t}"
			Ok((_, Binary(_))) => "binary?"
			Err(e) => show_err(e)
		},
	)
	r2 = send_receive!(conn, Binary([1, 2, 3]))
	step!(
		io,
		match r2 {
			Ok((_, Binary(b))) => "binary ${Str.inspect(b)}"
			Ok((_, Text(_))) => "text?"
			Err(e) => show_err(e)
		},
	)
	r3 = conn.buffered_amount!()
	step!(
		io,
		match r3 {
			Ok(n) => "buffered ${n.to_str()}"
			Err(e) => show_err(e)
		},
	)
	r4 = conn.receive_within!(100)
	step!(
		io,
		match r4 {
			Ok((_, TimedOut)) => "timed out"
			Ok((_, Message(_))) => "message?"
			Err(e) => show_err(e)
		},
	)
	r5 = conn.ping!([1])
	step!(
		io,
		match r5 {
			Ok(_) => "pinged"
			Err(e) => show_err(e)
		},
	)
	r6 = conn.close!(1001, "")
	step!(
		io,
		match r6 {
			Ok(_) => "closed 1001?"
			Err(e) => show_err(e)
		},
	)
	# The server closes: the next receive gives the closure.
	_ = conn.send!(Text("close 4001 bye"))
	r7 = conn.receive!()
	step!(
		io,
		match r7 {
			Ok(_) => "message?"
			Err(e) => show_err(e)
		},
	)
	r8 = conn.send!(Text("after"))
	step!(
		io,
		match r8 {
			Ok(_) => "sent?"
			Err(e) => show_err(e)
		},
	)
	# A message over the limit fails the connection (1009, by us).
	small = WebSocket.connect!(io, { url: "/ws/echo?who=small", max_message: 10 })
	r9 =
		match small {
			Ok(o) => send_receive!(o.conn, Text("big 100"))
			Err(e) => Err(e)
		}
	step!(
		io,
		match r9 {
			Ok(_) => "message?"
			Err(e) => show_err(e)
		},
	)
	# No such route: the connect fails.
	r10 = WebSocket.connect!(io, { url: "/ws/nope" })
	step!(
		io,
		match r10 {
			Ok(_) => "opened?"
			Err(e) => show_err(e)
		},
	)
	# A narrowed `Io` without `net` cannot connect.
	no_net = io.restrict({ net: Bool.False, stdio: Bool.True, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False })
	r11 = WebSocket.connect!(no_net, { url: "/ws/echo?who=denied" })
	step!(
		io,
		match r11 {
			Ok(_) => "opened?"
			Err(Refused(_)) => "denied"
			Err(e) => show_err(e)
		},
	)
	step!(io, "done")
	Ok({})
}

# ---- a connection for the life of a panel: a task node opens it, stores it in
# the model (a handler sends on it) and receives until the panel closes; then
# the task is canceled in its `receive!` and the connection closes with it.

panel_socket! : Io(Model) => Try({}, [Canceled])
panel_socket! = |io|
	match WebSocket.connect!(io, { url: "/ws/echo?who=panel" }) {
		Ok(opened) => {
			io.defer!(|m| { ..m, link: Offline })
			io.write!(|m| { ..m, panel: "open", link: Online(opened.conn) })
			while True {
				match opened.conn.receive!() {
					Ok((_, Text(t))) => io.write!(|m| { ..m, echoes: m.echoes.append(t) })
					Ok((_, Binary(_))) => {}
					Err(Canceled) => return Err(Canceled)
					Err(e) => {
						io.write!(|m| { ..m, panel: show_err(e) })
						return Ok({})
					}
				}
			}
		}
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|m| { ..m, panel: show_err(e) })
			Ok({})
		}
	}

# A handler sends: `send!` never waits, so it works outside a task.
send_ping! : Model, Ctx(Model) => Model
send_ping! = |m, _ctx|
	match m.link {
		Online(conn) =>
			match conn.send!(Text("ping ${m.echoes.len().to_str()}")) {
				Ok(_) => m
				Err(e) => { ..m, panel: "not sent: ${show_err(e)}" }
			}
		Offline => { ..m, panel: "offline" }
	}

# ---- `Task.scope!` per connection: the connection closes when the scope
# returns, and a receiving helper spawned in it is canceled.

scoped! : Io(Model) => Try({}, [Canceled])
scoped! = |io| {
	got = Task.scope!(
		io,
		|s|
			match WebSocket.connect!(s, { url: "/ws/echo?who=scoped" }) {
				Ok(opened) => {
					helper = Task.spawn!(s, |_| opened.conn.receive!())
					_ = opened.conn.send!(Text("one"))
					match helper.await!() {
						Ok((_, Text(t))) => t
						_ => "?"
					}
				}
				Err(e) => show_err(e)
			},
	)
	io.write!(|m| { ..m, scoped: got })
	Ok({})
}

button : Str, Str, Attr(Model) -> View(Model)
button = |id, label, handler| el("button", [attr("id", id), handler], [text(label)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("h1", [], [text("WebSockets")]),
			button("echo", "Echo", on_click_run(|m| { ..m, steps: [] }, echo!)),
			el("p", [attr("id", "steps")], [text_of(|m| Str.join_with(m.steps, "|"))]),
			button("toggle", "Toggle panel", on_click(|m| { ..m, open: !m.open })),
			show(|m| m.open, el("div", [attr("id", "panel")], [Html.task("panel socket", panel_socket!)])),
			el("p", [attr("id", "panel-status")], [text_of(|m| m.panel)]),
			button("send", "Send", on_click_with(send_ping!)),
			el("p", [attr("id", "echoes")], [text_of(|m| Str.join_with(m.echoes, ","))]),
			el(
				"p",
				[attr("id", "link")],
				[
					text_of(
						|m| match m.link {
							Online(_) => "online"
							Offline => "offline"
						},
					),
				],
			),
			button("scoped", "Scoped", on_click_run(|m| m, scoped!)),
			el("p", [attr("id", "scoped-out")], [text_of(|m| m.scoped)]),
		],
	)
