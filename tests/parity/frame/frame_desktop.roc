app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import html.Html exposing [attr, attr_of, el, text, text_of, on_click]
import core.View
import core.Ctx
import core.Motion

# Step A9 (docs/ANIMATION_DESIGN.md 8.7): values that move (`core.Motion`) and the frame
# clock (`Html.on_frame`). One app on two hosts, held to the same values by the frame_*.txt
# scripts of this directory. This is the desktop copy (a draft until the desktop half);
# frame_web.roc is the same app on the other host (only the platform line differs).
#
# `bar` is a linear tween of 200 ms, `spring` a critically damped spring (stiffness 100,
# damping 20), so the values at virtual times are exact. Each has a frame subscription in a
# `show` on `moving()`, in a label scope of its field: a frame calls only the holes that
# read the field (`bar`: the show, `#bar`, `#barbox`; `spring`: the show, `#spring`), not
# `#other`. The texts are the values in thousandths. The buttons: `#go` (bar to 1),
# `#back` (bar to 0), `#stop` (bar stays where it is), `#kick` (spring to 100), `#inc` (`other` + 1).
Model : { bar : Motion.Tween, spring : Motion.Spring, other : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { bar: Motion.tween({ duration: 200 }), spring: Motion.spring({ stiffness: 100.0, damping: 20.0 }), other: 0 }

milli : F64 -> Str
milli = |v| (F64.round_to_i64_try(v * 1000.0) ?? 0).to_str()

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\button { display: block; height: 20px; margin: 0; padding: 0; border: 0; }
	\\p { margin: 0; height: 20px; }
	\\#barbox { height: 10px; background: rgb(0, 0, 255); }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "go"), on_click(|m| { ..m, bar: m.bar.to(1.0) })], [text("go")]),
			el("button", [attr("id", "back"), on_click(|m| { ..m, bar: m.bar.to(0.0) })], [text("back")]),
			el("button", [attr("id", "stop"), on_click(|m| { ..m, bar: m.bar.set(m.bar.value()) })], [text("stop")]),
			el("button", [attr("id", "kick"), on_click(|m| { ..m, spring: m.spring.to(100.0) })], [text("kick")]),
			el("button", [attr("id", "inc"), on_click(|m| { ..m, other: m.other + 1 })], [text("other")]),
			Html.scope(
				"bar",
				el(
					"div",
					[],
					[
						Html.show(|m| m.bar.moving(), Html.on_frame(|t, m| { ..m, bar: m.bar.step(t) })),
						el("p", [attr("id", "bar")], [text_of(|m| milli(m.bar.value()))]),
						el("div", [attr("id", "barbox"), attr_of("style", |m| "width: ${milli(m.bar.value() / 10.0)}px")], []),
					],
				),
			),
			Html.scope(
				"spring",
				el(
					"div",
					[],
					[
						Html.show(|m| m.spring.moving(), Html.on_frame(|t, m| { ..m, spring: m.spring.step(t) })),
						el("p", [attr("id", "spring")], [text_of(|m| milli(m.spring.value()))]),
					],
				),
			),
			Html.scope("other", el("p", [attr("id", "other")], [text_of(|m| m.other.to_str())])),
		],
	)
