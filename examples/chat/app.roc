app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.7/EBNZjRmQ5PZiJAE5UMUFePtQFdb1FnsQX1qagVuiCwM9.tar.zst",
}

import core.App
import core.Io
import core.Ctx
import core.View
import html.Html exposing [attr, el, on_with, prop_of, task, text, text_of]
import pf.Task
import pf.WebSocket
import ws.Ws

# Chat on the web: the task code of examples/dvui/chat.roc, unchanged from
# `keep_open!` to `typed!` (two websockets open for the life of the screen, each
# reconnecting with a growing delay; the history over HTTP at the same time;
# "x is typing" for 3 s after x's last typing event; our own typing state ends
# 2 s after our last key). Only the app header, `init!` and the view differ:
# `Html` instead of `Dvui`, and the page's own server instead of a command-line
# URL. The dev server (platforms/web/www/serve.mjs) has /api/history,
# /ws/chat and /ws/presence (each message goes to every connection).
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

main = App.{ init!, view }

## The flags are the chat server's base URL; "" is the page's own server.
init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| { api: flags, messages: [], draft: "", typing: [], me_typing: False, status: "connecting", chat: Offline, presence: Offline }

## The WebSocket URL of an HTTP base URL: `https:` becomes `wss:`, `http:` `ws:`;
## "" (the page's own server) stays "": the runtime resolves `/ws/chat` against the page.
ws_base : Str -> Str
ws_base = |http|
	if http.starts_with("https://") {
		"wss://${http.drop_prefix("https://")}"
	} else if http.starts_with("http://") {
		"ws://${http.drop_prefix("http://")}"
	} else {
		http
	}

## Keep a socket open. `session!` runs while it is connected and gives how
## the connection ended. Reconnects after 0.5 s, doubling up to 30 s.
## Ends only when canceled (its view node goes, or the app quits). One scope
## per connection: the connection (and whatever `session!` spawns) ends with it.
keep_open! : Io(Model), Str, (Model, Link -> Model), (Io(Model), WebSocket.Conn => WebSocket.Error) => Try({}, [Canceled])
keep_open! = |io, path, set_link, session!| {
	url = "${ws_base(io.read!(|m| m.api))}${path}"
	var $backoff = 500.U64
	while True {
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
	while True {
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
	while True {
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
				Ok(_) => { ..m, draft: "", me_typing: False }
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
			io.write!(|x| { ..x, me_typing: False })
			Ok({})
		},
	)
	{ ..m, draft: text, me_typing: True }
}

typing_line : Model -> Str
typing_line = |m|
	match m.typing {
		[] => ""
		[one] => "${one} is typing..."
		many => "${Str.join_with(many, ", ")} are typing..."
	}

link : Link -> Str
link = |l|
	match l {
		Online(_) => "online"
		Offline => "offline"
	}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			task("history", history!),
			task("chat socket", chat_socket!),
			task("presence socket", presence_socket!),
			el("p", [attr("id", "status")], [text_of(|m| m.status)]),
			el("p", [attr("id", "links")], [text_of(|m| "chat ${link(m.chat)}, presence ${link(m.presence)}")]),
			el("ul", [attr("id", "messages")], [text_of(|m| Str.join_with(m.messages, "\n"))]),
			el("p", [attr("id", "typing")], [text_of(typing_line)]),
			el(
				"form",
				[attr("id", "send"), on_with("submit", |_, m, ctx| send_draft!(m, ctx))],
				[
					el("input", [attr("id", "draft"), prop_of("value", |m| m.draft), on_with("input", typed!)], []),
					el("button", [attr("type", "submit")], [text("Send")]),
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

expect ws_base("https://a.test:8443") == "wss://a.test:8443" and ws_base("http://a.test") == "ws://a.test" and ws_base("") == ""
