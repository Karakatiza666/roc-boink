app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx
import core.Motion

# Step A9 (docs/ANIMATION_DESIGN.md 8.7.5; scripts/blitz.sh frame_window_check): in a real
# window, a mounted `frame` subscription draws frames, and the loop goes idle after its
# UNSUB. The tween of 1 s starts at the first frame (its target is set at init); its frame
# subscription is in a `show` on `moving()`, so it goes when the value settled. Nothing is
# injected.
Model : { bar : Motion.Tween }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { bar: Motion.tween({ duration: 1000 }).to(1.0) }

milli : F64 -> Str
milli = |v| (F64.round_to_i64_try(v * 1000.0) ?? 0).to_str()

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\p { margin: 0; height: 20px; }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			Html.show(|m| m.bar.moving(), Html.on_frame(|t, m| { ..m, bar: m.bar.step(t) })),
			el("p", [attr("id", "bar")], [text_of(|m| milli(m.bar.value()))]),
		],
	)
