app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of, on_click]
import core.View
import core.Ctx

# Step A9 (docs/ANIMATION_DESIGN.md 8.7.5; tests/blitz/queue/frames.scm): the order of
# several `frame` subscriptions in one frame. `#start` mounts `a` and `b`. Each fire adds
# its name and time to `log`. The 2nd fire of `a` unmounts `b` (so `b` does not fire in that
# frame), its 3rd mounts `c` (which waits for the next frame), its 4th unmounts `a` itself.
# `c` unmounts itself at its first fire.
Model : { a : Bool, b : Bool, c : Bool, n : U64, log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { a: Bool.False, b: Bool.False, c: Bool.False, n: 0, log: "" }

ms : F64 -> Str
ms = |t| (F64.round_to_i64_try(t) ?? 0).to_str()

fire_a : F64, Model -> Model
fire_a = |t, m| {
	n = m.n + 1
	{ ..m, n, log: "${m.log}/a${ms(t)}", a: n < 4, b: m.b and n != 2, c: m.c or n == 3 }
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "start"), on_click(|m| { ..m, a: Bool.True, b: Bool.True })], [text("start")]),
			Html.show(|m| m.a, Html.on_frame(fire_a)),
			Html.show(|m| m.b, Html.on_frame(|t, m| { ..m, log: "${m.log}/b${ms(t)}" })),
			Html.show(|m| m.c, Html.on_frame(|t, m| { ..m, c: Bool.False, log: "${m.log}/c${ms(t)}" })),
			el("p", [attr("id", "log")], [text_of(|m| m.log)]),
		],
	)
