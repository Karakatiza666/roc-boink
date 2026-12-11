app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [el, on_port_with, show, text, text_of]
import core.View
import core.Ctx

# The Joy ports example (niclas-ahden/joy) on the block host.
# `app.sendPort("excitement", v)` fires the port subscription. Its handler
# logs and sends the level to the JS handler of port "level" (`app.onPort`).
# At level 3 the `show` branch with the subscription hides, so later sends do nothing.
Model : I64

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.port_send!("status", "listening")
	0
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			show(
				|m| m == 0,
				el(
					"div",
					[],
					[
						el("p", [], [text("Open the browser console and run:")]),
						el("pre", [], [text("setInterval(() => app.sendPort(\"excitement\", \"\"), 1000)")]),
					],
				),
			),
			show(|m| m > 0, el("h1", [Html.attr("id", "level")], [text_of(|m| "Your excitement level for Roc: ${m.to_str()}")])),
			show(|m| m >= 3, el("p", [Html.attr("id", "capped")], [text("Whoah, let's calm down! I've stopped the ticker.")])),
			show(
				|m| m < 3,
				on_port_with(
					"excitement",
					|_, m, ctx| {
						ctx.log!("Time passes slowly now... ${m.to_str()}")
						ctx.port_send!("level", (m + 1).to_str())
						m + 1
					},
				),
			),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
