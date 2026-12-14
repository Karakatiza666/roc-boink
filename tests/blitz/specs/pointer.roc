app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on, text, text_of]
import core.View
import core.Ctx

# The app of tests/blitz/specs/pointer.scm (docs/BOINK_SPECS.md 6.3, SP3b): the host
# steps of the Blitz driver that take a spec locator (expect-rect, drag, wheel, bench
# wheel) and expect-title (the `boink-window` names the window). A box of a known size,
# a pad that counts its pointer moves, and a list that shows its scroll offset.
# Row EV3, what only the Blitz host has: the moves of one pass of the loop as one call with
# their samples (`ink`), the wheel turns of a pass summed and a trackpad pinch as a zoom
# wheel (`zoom`), the pointer lock with Escape and the raw motion (`lock`), a pen's pressure,
# tilt and twist (`pen`), and a checkbox's `input` before its `change` (`order`).
Model : { moves : U64, scrolled : Str, ink : Str, zoom : Str, lock : Str, pen : Str, order : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { moves: 0, scrolled: "none", ink: "", zoom: "", lock: "", pen: "", order: "" }

num : F64 -> Str
num = |x| x.to_str()

view : View(Model)
view =
	el(
		"boink-window",
		[attr("title", "Pointer")],
		[
			el("div", [attr("id", "box"), attr("style", "width: 200px; height: 100px")], [text("box")]),
			el(
				"div",
				[attr("id", "pad"), attr("style", "width: 200px; height: 40px"), on("pointermove", |_, m| { ..m, moves: m.moves + 1 })],
				[text_of(|m| "moves ${m.moves.to_str()}")],
			),
			el(
				"div",
				[attr("id", "list"), attr("style", "width: 200px; height: 60px; overflow: auto"), on("scroll", |d, m| { ..m, scrolled: d })],
				[el("div", [attr("style", "height: 400px")], [text("long")])],
			),
			el("p", [attr("id", "scrolled")], [text_of(|m| "scroll ${m.scrolled}")]),
			el(
				"div",
				[attr("id", "ink"), attr("style", "width: 200px; height: 40px"), Html.on_pointer_samples(|e, m| { ..m, ink: "${m.ink}${e.samples.len().to_str()} " })],
				[text("ink")],
			),
			el("p", [attr("id", "inkout")], [text_of(|m| m.ink)]),
			el(
				"div",
				[attr("id", "zoom"), attr("style", "width: 200px; height: 40px"), Html.on_wheel(|w, m| { ..m, zoom: "${m.zoom}${num(w.dy)}${if w.zoom "z" else ""} " })],
				[text("zoom")],
			),
			el("p", [attr("id", "zoomout")], [text_of(|m| m.zoom)]),
			el(
				"div",
				[
					attr("id", "lock"),
					attr("style", "width: 200px; height: 40px"),
					Html.on_pointer_down({ capture: Bool.False, lock: Bool.True, samples: Bool.False }, |_, m| { ..m, lock: "${m.lock}down " }),
					Html.on_lock(|on, m| { ..m, lock: "${m.lock}${if on "L+" else "L-"} " }),
					Html.on_pointer(Move, |e, m| { ..m, lock: "${m.lock}mv ${num(e.movement.x)} ${num(e.movement.y)} " }),
				],
				[text("lock")],
			),
			el("p", [attr("id", "lockout")], [text_of(|m| m.lock)]),
			el(
				"div",
				[attr("id", "pen"), attr("style", "width: 200px; height: 40px"), Html.on_pointer(Down, |e, m| { ..m, pen: "${Str.inspect(e.kind)} pr${num(e.pressure)} tilt ${num(e.tilt.x)} ${num(e.tilt.y)} tw ${num(e.twist)}" })],
				[text("pen")],
			),
			el("p", [attr("id", "penout")], [text_of(|m| m.pen)]),
			el(
				"input",
				[attr("id", "order"), attr("type", "checkbox"), Html.on_input(|_, m| { ..m, order: "${m.order}i " }), Html.on("change", |_, m| { ..m, order: "${m.order}c " })],
				[],
			),
			el("p", [attr("id", "orderout")], [text_of(|m| m.order)]),
		],
	)
