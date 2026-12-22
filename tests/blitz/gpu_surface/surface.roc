app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, show, text]
import core.View
import core.Ctx
import core.Io
import pf.Window

# The Blitz display path of `<canvas data-gpu>` (tests/blitz/gpu_surface/run.py): a red band, the
# canvas (a gradient, host/src/gpu_surface.rs) and a green band, at fixed places in a
# 300x240 window. Arguments: `two` a second such window at x 400; `grows` the windows grow to
# 360x300 and the canvas with them after 2.5 s; `drops` the canvas leaves after 2.5 s and comes
# back after 2.5 s more (its texture goes and a new one is made); `spins` a small animation
# draws every frame (the frame time); `plain` a box of the same size in the canvas's place,
# no canvas (the frame time without it); `dyn` the
# canvas's `data-gpu` comes from the model (an attribute op, not the template's); `big` an
# 800x400 window.
Model : { two : Bool, grows : Bool, grown : Bool, drops : Bool, canvas : Bool, spins : Bool, plain : Bool, dyn : Bool, big : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| {
	two: args.contains("two"),
	grows: args.contains("grows"),
	grown: Bool.False,
	drops: args.contains("drops"),
	canvas: Bool.True,
	spins: args.contains("spins"),
	plain: args.contains("plain"),
	dyn: args.contains("dyn"),
	big: args.contains("big"),
}

step! : Io(Model) => Try({}, [Canceled])
step! = |io| {
	m = io.read!(|n| n)
	if m.grows {
		io.sleep!(2500)?
		io.write!(|n| { ..n, grown: Bool.True })
	}
	if m.drops {
		io.sleep!(2500)?
		io.write!(|n| { ..n, canvas: Bool.False })
		io.sleep!(2500)?
		io.write!(|n| { ..n, canvas: Bool.True })
	}
	Ok({})
}

css : Str
css =
	\\html, body { margin: 0; background: rgb(255, 255, 255); }
	\\.band { height: 40px; }
	\\#top { background: rgb(255, 0, 0); }
	\\#bottom { background: rgb(0, 255, 0); }
	\\.surface { display: block; width: 100%; height: calc(100vh - 80px); }
	\\#spin { position: absolute; top: 4px; left: 4px; width: 8px; height: 8px; background: rgb(0, 0, 0); animation: spin 1s linear infinite; }
	\\@keyframes spin { from { opacity: 1 } to { opacity: 0.5 } }

page : View(Model)
page =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("div", [attr("id", "top"), attr("class", "band")], []),
			show(|m| m.canvas and !m.plain and !m.dyn, el("canvas", [attr("class", "surface"), attr("data-gpu", "fractal")], [])),
			show(|m| m.canvas and !m.plain and m.dyn, el("canvas", [attr("class", "surface"), Html.attr_of("data-gpu", |_| "fractal")], [])),
			show(|m| m.canvas and m.plain, el("div", [attr("class", "surface")], [])),
			el("div", [attr("id", "bottom"), attr("class", "band")], []),
			show(|m| m.spins, el("div", [attr("id", "spin")], [])),
		],
	)

size = |title, x|
	[Window.title(title), Html.attr_of("size", |m| if m.big "800x400" else if m.grown "360x300" else "300x240")].concat(Window.position(x, 0))

view : View(Model)
view =
	el(
		"div",
		[],
		[
			Window.window(size("Surface", 0), page),
			show(|m| m.two, Window.window(size("Surface two", 400), page)),
			Html.task("step", step!),
		],
	)
