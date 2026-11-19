app [Model, init!, view] {
	pf: platform "../../platforms/desktop/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
	ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.7/EBNZjRmQ5PZiJAE5UMUFePtQFdb1FnsQX1qagVuiCwM9.tar.zst",
}

import core.Io
import core.Ctx
import core.View
import dvui.Dvui
import pf.Task
import pf.WebSocket
import ws.Ws
import core.TestHost

# Chat: two websockets open for the life of the screen (messages and
# presence), each reconnecting with a growing delay; the history over HTTPS at
# the same time; "x is typing" for 3 s after x's last typing event; our own
# typing state ends 2 s after our last key.
Link : [Offline, Online(WebSocket.Conn)]

Model : {
	api : Str,
	messages : List(Str),
	draft : Str,
	typing : List(Str),
	me_typing : Bool,
	status : Str,
	chat : Link,
	presence : Link,
}

## The first argument is the chat server's base URL (tests point it at a
## local server); the sockets are on the same host.
init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { api: arg_or(args, "https://chat.example.com"), messages: [], draft: "", typing: [], me_typing: Bool.False, status: "connecting", chat: Offline, presence: Offline }

## The first command-line argument, or `default`.
arg_or : Str, Str -> Str
arg_or = |args, default|
	match args.split_on("\n") {
		[first, ..] if first != "" => first
		_ => default
	}

## The WebSocket URL of an HTTP base URL: `https:` becomes `wss:`, `http:` `ws:`.
ws_base : Str -> Str
ws_base = |http|
	if http.starts_with("https://") {
		"wss://${http.drop_prefix("https://")}"
	} else {
		"ws://${http.drop_prefix("http://")}"
	}

## Keep a socket open. `session!` runs while it is connected and gives how
## the connection ended. Reconnects after 0.5 s, doubling up to 30 s.
## Ends only when canceled (its view node goes, or the app quits). One scope
## per connection: the connection (and whatever `session!` spawns) ends with it.
keep_open! : Io(Model), Str, (Model, Link -> Model), (Io(Model), WebSocket.Conn => WebSocket.Error) => Try({}, [Canceled])
keep_open! = |io, path, set_link, session!| {
	url = "${ws_base(io.read!(|m| m.api))}${path}"
	var $backoff = 500.U64
	while Bool.True {
		ended = Task.scope!(
			io,
			|s|
				match WebSocket.connect!(s, { url: url }) {
					Ok(opened) => {
						s.write!(|m| set_link(m, Online(opened.conn)))
						e = session!(s, opened.conn)
						s.write!(|m| set_link(m, Offline))
						Ended(e)
					}
					Err(e) => NotOpened(e)
				},
		)
		match ended {
			Ended(Canceled) | NotOpened(Canceled) => return Err(Canceled)
			Ended(_) => {
				$backoff = 500
			}
			NotOpened(_) => {}
		}
		io.sleep!($backoff)?
		$backoff = ($backoff * 2).min(30_000)
	}
}

## Receive until the connection ends; each text goes to `on_text!`.
pump! : Io(Model), WebSocket.Conn, (Io(Model), Str => {}) => WebSocket.Error
pump! = |io, conn, on_text!| {
	while Bool.True {
		match conn.receive!() {
			Ok((_, Text(text))) => on_text!(io, text)
			Ok((_, Binary(_))) => {}
			Err(err) => return err
		}
	}
}

## The chat socket: each message is a line "user\ttext".
chat_socket! : Io(Model) => Try({}, [Canceled])
chat_socket! = |io|
	keep_open!(
		io,
		"/ws/chat",
		|m, link| { ..m, chat: link },
		|c, conn| pump!(c, conn, |i, text| i.write!(|m| { ..m, messages: m.messages.append(text.replace_each("\t", ": ")) })),
	)

## The presence socket: "typing\tuser" events, and our heartbeat every 20 s
## for as long as this connection lives (a scope: it stops with the connection).
presence_socket! : Io(Model) => Try({}, [Canceled])
presence_socket! = |io|
	keep_open!(
		io,
		"/ws/presence",
		|m, link| { ..m, presence: link, typing: [] },
		|c, conn|
			Task.scope!(
				c,
				|s| {
					_beat = Task.spawn!(s, |h| heartbeat!(h, conn))
					pump!(s, conn, on_presence!)
				},
			),
	)

heartbeat! : Io(Model), WebSocket.Conn => Try({}, [Canceled])
heartbeat! = |io, conn| {
	while Bool.True {
		io.sleep!(20_000)?
		_ = conn.send!(Text("alive"))
	}
}

## "x is typing" for 3 s after x's last event: one timer for each user, and a
## new event replaces the user's timer (latest wins).
on_presence! : Io(Model), Str => {}
on_presence! = |io, text|
	match text.split_first("\t") {
		Ok({ before: "typing", after: user }) => {
			io.write!(|m| if (m.typing.contains(user)) m else { ..m, typing: m.typing.append(user) })
			io.latest!(
				"typing ${user}",
				|t| {
					t.sleep!(3_000)?
					t.write!(|m| { ..m, typing: m.typing.drop_if(|u| u == user) })
					Ok({})
				},
			)
		}
		_ => {}
	}

## The history, once, over HTTPS, at the same time as the sockets connect.
history! : Io(Model) => Try({}, [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
history! = |io| {
	api = io.read!(|m| m.api)
	body = io.get_text!("${api}/api/history?limit=50")?
	old = body.split_on("\n").drop_if(|l| l == "").map(|l| l.replace_each("\t", ": "))
	io.write!(|m| { ..m, messages: old.concat(m.messages), status: "ready" })
	Ok({})
}

## A handler sends at once: `send!` never waits, so no task is needed.
send_draft! : Model, Ctx(Model) => Model
send_draft! = |m, _ctx|
	match m.chat {
		Online(conn) =>
			match conn.send!(Text(m.draft)) {
				Ok(_) => { ..m, draft: "", me_typing: Bool.False }
				Err(err) => { ..m, status: "not sent: ${Str.inspect(err)}" }
			}
		Offline => { ..m, status: "offline: not sent" }
	}

## Typing: tell the others on our first key, and end our typing state 2 s
## after our last key.
typed! : Str, Model, Ctx(Model) => Model
typed! = |text, m, ctx| {
	if !m.me_typing {
		match m.presence {
			Online(conn) => {
				_ = conn.send!(Text("typing\tme"))
				{}
			}
			Offline => {}
		}
	}
	ctx.latest!(
		"me typing",
		|io| {
			io.sleep!(2_000)?
			io.write!(|x| { ..x, me_typing: Bool.False })
			Ok({})
		},
	)
	{ ..m, draft: text, me_typing: Bool.True }
}

typing_line : Model -> Str
typing_line = |m|
	match m.typing {
		[] => ""
		[one] => "${one} is typing..."
		many => "${Str.join_with(many, ", ")} are typing..."
	}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Chat"), Dvui.size(480, 560)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.task("history", history!),
					Dvui.task("chat socket", chat_socket!),
					Dvui.task("presence socket", presence_socket!),
					Dvui.text_of(|m| m.status),
					lines(|m| m.messages),
					Dvui.text_of(typing_line),
					Dvui.row(
						[Dvui.gap(8)],
						[
							Dvui.text_input([Dvui.width(Fill), Dvui.value_of(|m| m.draft), Dvui.on_input_with(typed!), Dvui.on_submit_with(|_, m, ctx| send_draft!(m, ctx))]),
							Dvui.button([Dvui.on_click_with(send_draft!)], [Dvui.text("Send")]),
						],
					),
				],
			),
		],
	)

# Generic roc-websocket code runs on this platform's connections unchanged.
_echo_once! : WebSocket.Conn => Try(WebSocket.Conn, Ws.Error(WebSocket.Errors))
_echo_once! = |conn| {
	(conn2, msg) = (WebSocket.ops.receive!)(conn)?
	(WebSocket.ops.send!)(conn2, msg)
}

## A list of lines, one text.
lines : (s -> List(Str)) -> View(s)
lines = |f| Dvui.label([Dvui.wrap(Words)], [Dvui.text_of(|m| Str.join_with(f(m), "\n"))])

# The three tasks run for the life of the screen.
expect {
	m = { api: "http://a.test", messages: [], draft: "", typing: [], me_typing: Bool.False, status: "", chat: Offline, presence: Offline }
	TestHost.start(view, m).tasks() == ["history ", "chat socket ", "presence socket "]
}

expect ws_base("https://a.test:8443") == "wss://a.test:8443" and ws_base("http://a.test") == "ws://a.test"
