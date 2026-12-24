app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click_with, on_lock, on_pointer_down, text, text_of]

# What `Frame.Input.controls` says, kept by a frame loop with no GPU
# (tests/spec/specs/controls.scm and tests/e2e/controls_web.mjs). `#show` writes the facts as
# text; `p` also posts to a closed port, so an arrival turn comes.
Facts : {
	a : U64,
	space : U64,
	down : Str,
	dx : I64,
	dy : I64,
	x : I64,
	y : I64,
	held : Str,
	presses : U64,
	locked : Str,
	arrivals : U64,
	arrival_edges : U64,
	enc : Encoder,
	post : Bool,
}

Model : { game : Facts, shown : Str }

main = App.{ init!, view, game: Frame.loop({ surface: "pad", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out) }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	game: { a: 0, space: 0, down: "", dx: 0, dy: 0, x: 0, y: 0, held: "", presses: 0, locked: "no", arrivals: 0, arrival_edges: 0, enc: Encoder.new({}), post: Bool.False },
	shown: "",
}

flag : Bool, Str -> Str
flag = |on, name| if (on) name else ""

step : Facts, Frame.Input -> Facts
step = |w, i| {
	c = i.controls
	moved = c.mouse_delta()
	at = c.pointer()
	edges = (if (c.key_pressed(KeyA)) 1 else 0) + (if (c.button_pressed(Primary)) 1 else 0)
	arrival = i.turn != Vsync
	post = !arrival and c.key_pressed(KeyP)
	{
		..w,
		a: w.a + (if (c.key_pressed(KeyA)) 1 else 0),
		space: w.space + (if (c.key_pressed(Space)) 1 else 0),
		down: Str.concat(Str.concat(flag(c.key_down(ShiftLeft), "Shift"), flag(c.key_down(ArrowUp), "Up")), flag(c.key_down(KeyA), "A")),
		dx: w.dx + moved.dx.to_i64_wrap(),
		dy: w.dy + moved.dy.to_i64_wrap(),
		x: at.x.to_i64_wrap(),
		y: at.y.to_i64_wrap(),
		held: Str.concat(flag(c.button_down(Primary), "1"), flag(c.button_down(Secondary), "2")),
		presses: w.presses + (if (c.button_pressed(Primary)) 1 else 0),
		locked: if (c.pointer_locked()) "yes" else "no",
		arrivals: w.arrivals + (if (arrival) 1 else 0),
		arrival_edges: w.arrival_edges + (if (arrival) edges else 0),
		enc: if (post) w.enc.reset().post(99, 1, []) else w.enc.reset(),
		post,
	}
}

out : Facts -> Frame.Out
out = |w| { commands: if (w.post) w.enc.bytes() else [], changed: 0, run: Continue, on_arrival: w.post }

line : Facts -> Str
line = |g| "a ${g.a.to_str()} space ${g.space.to_str()} down [${g.down}] delta ${g.dx.to_str()},${g.dy.to_str()} at ${g.x.to_str()},${g.y.to_str()} held [${g.held}] presses ${g.presses.to_str()} lock ${g.locked} arrivals ${g.arrivals.to_str()} ${g.arrival_edges.to_str()}"

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "pad"), attr("tabindex", "0"), attr("style", "position:absolute; left:100px; top:100px; width:200px; height:100px; display:block")], []),
			el("div", [attr("id", "spot"), attr("style", "position:absolute; left:400px; top:300px; width:20px; height:20px")], [text("s")]),
			el("div", [attr("id", "lock"), attr("style", "position:absolute; left:100px; top:220px; width:40px; height:20px"), on_pointer_down({ capture: Bool.False, lock: Bool.True, samples: Bool.False }, |_, m| m), on_lock(|_, m| m)], [text("lock")]),
			el("input", [attr("id", "field"), attr("aria-label", "field")], []),
			el("div", [attr("id", "keys"), attr("tabindex", "0")], [text("keys")]),
			el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: line(m.game) })], [text("show")]),
			el("p", [attr("id", "shown")], [text_of(|m| m.shown)]),
		],
	)
