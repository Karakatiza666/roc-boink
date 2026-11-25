app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import html.Html exposing [attr, el, text, on_click, show]
import core.View
import core.Attr
import core.Ctx
import core.Anim

# The built-in kinds of step A7 (docs/ANIMATION_DESIGN.md 8.5): one app on two hosts, held to the
# same values by the builtin_*.txt scripts of this directory. This is the desktop copy;
# builtin_web.roc is the same app on the other host (only the platform line differs).
# The desktop harness runs the scripts here (scripts/desktop.sh ui parity/builtin/...): a draft until the desktop half (docs/ANIMATION_DESIGN.md 8.5.5).
#
# The `show` part `#box` has one element per kind, all 200 ms and linear (so the values at
# fixed times are exact), and three others: `#mix` (an intro and an outro of two kinds, the
# intro with a delay), `#def` (`fade({})`: the defaults, 400 ms linear) and `#css` (the `css`
# kind next to the built-ins). `#always` plays under reduced motion too. The part `#part2`
# (`#toggle2`) has one fade with the spec of `#fade`.
#
# Step D4b (8.5.7): the part `#box3` (`#toggle3`) has `#cust` (`Anim.custom`: opacity `t`,
# `translateX(u * 40px)` and `margin-left: u * 8px`, 200 ms linear), `#lin` (a fade with the easing
# `linear(0, 0.25 50%, 1)`) and `#glob` (the spec that `transition:fade|global|always={{...}}`
# lowers to: `.global().always()`). They are not in `#box`, so the scripts of A7 keep their values.
Model : { open : Bool, open2 : Bool, open3 : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.False, open2: Bool.False, open3: Bool.False }

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\.k { width: 100px; height: 20px; margin: 0; padding: 0; background: rgb(0, 0, 255); }
	\\#css { transition: opacity 200ms linear; }
	\\#css[data-closed] { opacity: 0; }

box : Str, List(Attr(Model)) -> View(Model)
box = |id, attrs| el("div", [attr("id", id), attr("class", "k")].concat(attrs), [])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "toggle"), on_click(|m| { ..m, open: !m.open })], [text("toggle")]),
			el("button", [attr("id", "toggle2"), on_click(|m| { ..m, open2: !m.open2 })], [text("toggle2")]),
			show(
				|m| m.open,
				el(
					"div",
					[attr("id", "box")],
					[
						box("fade", [Html.transition(Anim.fade({ duration: 200, easing: "linear" }))]),
						box("fly", [Html.transition(Anim.fly({ duration: 200, easing: "linear", y: 20 }))]),
						box("slide", [Html.transition(Anim.slide({ duration: 200, easing: "linear" }))]),
						box("scale", [Html.transition(Anim.scale({ duration: 200, easing: "linear", start: 0.5 }))]),
						box("blur", [Html.transition(Anim.blur({ duration: 200, easing: "linear", amount: 10 }))]),
						box("mix", [Html.intro(Anim.fade({ duration: 200, easing: "linear", delay: 100 })), Html.outro(Anim.fly({ duration: 200, easing: "linear", x: 40 }))]),
						box("def", [Html.transition(Anim.fade({}))]),
						box("always", [Html.transition(Anim.fade({ duration: 200, easing: "linear" }).always())]),
						box("css", [Html.transition(Anim.css({}))]),
					],
				),
			),
			show(|m| m.open2, el("div", [attr("id", "part2")], [box("p2", [Html.transition(Anim.fade({ duration: 200, easing: "linear" }))])])),
			el("button", [attr("id", "toggle3"), on_click(|m| { ..m, open3: !m.open3 })], [text("toggle3")]),
			show(
				|m| m.open3,
				el(
					"div",
					[attr("id", "box3")],
					[
						box("cust", [Html.transition(Anim.custom({ duration: 200, css: |t, u| "opacity: ${t.to_str()}; transform: translateX(${(u * 40).to_str()}px); margin-left: ${(u * 8).to_str()}px" }))]),
						box("lin", [Html.transition(Anim.fade({ duration: 200, easing: "linear(0, 0.25 50%, 1)" }))]),
						box("glob", [Html.transition(Anim.fade({ duration: 200, easing: "linear" }).global().always())]),
					],
				),
			),
		],
	)
