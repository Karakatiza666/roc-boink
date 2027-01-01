app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]
import pf.WebSocket

# A game that sends to the network (tests/spec/specs/tape_early.scm and tape_wake.scm): a turn with
# Space or D asks for a message, and a task in `when!` sends it. Space also refreshes the view, which
# wakes the task. D does not, so the task sends at the next update of the page, such as that of #wake.
World : { asks : U64, turns : U32, shows : Bool, list : Encoder }

Model : { game : World, sent : U64, wakes : U64, line : Str }

main = App.{ init!, view, game: Frame.loop({ surface: "board", at: "game", labels: ["asks"], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out) }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.latest!("line", line!)
	{ game: { asks: 0, turns: 0, shows: Bool.False, list: Encoder.new({}) }, sent: 0, wakes: 0, line: "closed" }
}

line! : Io(Model) => Try({}, [Canceled])
line! = |io|
	match WebSocket.connect!(io, { url: "/ws/echo" }) {
		Ok({ conn, .. }) => {
			io.write!(|m| { ..m, line: "open" })
			send_all!(io, conn)
		}
		Err(_) => Ok({})
	}

send_all! : Io(Model), WebSocket.Conn => Try({}, [Canceled])
send_all! = |io, conn| {
	n = io.when!(|m| if (m.game.asks > m.sent) Ok(m.sent + 1) else Err(Nothing))?
	_ = conn.send!(Text("ask ${n.to_str()}"))
	io.write!(|m| { ..m, sent: n })
	send_all!(io, conn)
}

step : World, Frame.Input -> World
step = |w, input| {
	shows = input.controls.key_pressed(Space)
	asks = if (shows or input.controls.key_pressed(KeyD)) w.asks + 1 else w.asks
	turns = w.turns + 1
	bytes = [turns, asks.to_u32_wrap()].fold([], |b, v| v.to_u64().append_le_bytes_to(b, 4) ?? [])
	{ asks, turns, shows, list: w.list.reset().post(0x80000007, input.frame, bytes) }
}

out : World -> Frame.Out
out = |w| { commands: w.list.bytes(), changed: if (w.shows) 1 else 0, run: Continue, on_arrival: Bool.False }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width:200px;height:100px;display:block")], []),
			el("button", [attr("id", "wake"), on_click_with(|m, _| { ..m, wakes: m.wakes + 1 })], [text("wake")]),
			el("p", [attr("id", "line")], [text_of(|m| m.line)]),
			el("p", [attr("id", "asks")], [text_of(|m| "asks ${m.game.asks.to_str()}")]),
			el("p", [attr("id", "sent")], [text_of(|m| "sent ${m.sent.to_str()}")]),
		],
	)
