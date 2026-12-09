app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, show]
import core.View
import core.Ctx
import core.Io
import html.Anim

# Step A4 leftover, done in A5 (docs/ANIMATION_DESIGN.md 8.4; scripts/blitz.sh
# guard_window_check): in a real window, the loop wakes at the 10 s guard of a leave with
# no other input. A task node hides `#pb` 300 ms after the start; the outro of `#pb` is a
# paused animation, which never ends and draws no frames, so only the guard ends the leave.
# After the task no timer runs. Nothing is injected.
Model : { b : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { b: Bool.True }

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\#pb { width: 100px; height: 20px; background: rgb(0, 128, 0); }
	\\#pb[data-leave] { animation: hold 1s linear paused; }
	\\@keyframes hold { from { opacity: 1; } to { opacity: 0; } }

hide! : Io(Model) => Try({}, [Canceled])
hide! = |io| {
	io.sleep!(300)?
	io.write!(|m| { ..m, b: Bool.False })
	Ok({})
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			show(|m| m.b, el("div", [attr("id", "pb"), Html.outro(Anim.css({}))], [])),
			Html.task("hide", hide!),
		],
	)
