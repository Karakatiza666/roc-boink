app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# DF3: `<input type=range>` (tests/parity/specs/range.scm), one app on the web and Blitz hosts.
# `#vol` (0 to 10) has its value from the model, which its `input` sets, as `bind:value` does;
# the others log their `input` and `change` with the event data. `#cs` (2 to 8, step 3) has no
# value, `#any` has `step=any`, `#dis` is disabled (a drag over it starts on `#disbox`, its box: a spec step refuses a
# disabled element), `#dr` is dragged. Each range is on a line of
# its own, at the left edge, so the pointer meets it at the same point on both hosts.
Model : { vol : Str, log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { vol: "3", log: "" }

add = |m, entry| { ..m, log: if (m.log == "") entry else "${m.log} ${entry}" }

# The bounds come before the type: Chromium keeps the value a range has when its `min`, `max`
# or `step` is set one by one after its type (2 to 8 step 3 with no value is then 8, from the 50
# of 0 to 100); HTML, and Blitz, compute it from the attributes, 5.
range = |id, attrs|
	el(
		"input",
		attrs.concat([
			attr("type", "range"),
			attr("id", id),
			Html.on("input", |v, m| add(m, "${id}.input(${v})")),
			Html.on("change", |v, m| add(m, "${id}.change(${v})")),
		]),
		[],
	)

logged = |id, attrs| el("div", [], [range(id, attrs)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("button", [attr("id", "clear"), Html.on_click(|m| { ..m, log: "" })], [text("clear")]),
			el("p", [attr("id", "log")], [text_of(|m| if (m.log == "") "none" else m.log)]),
			el(
				"div",
				[],
				[
					el(
						"input",
						[
							attr("type", "range"),
							attr("id", "vol"),
							attr("min", "0"),
							attr("max", "10"),
							Html.prop_of("value", |m| m.vol),
							Html.on("input", |v, m| { ..m, vol: v }),
						],
						[],
					),
				],
			),
			el("p", [attr("id", "volm")], [text_of(|m| m.vol)]),
			logged("cs", [attr("min", "2"), attr("max", "8"), attr("step", "3")]),
			logged("any", [attr("step", "any"), attr("value", "3.7")]),
			el("span", [attr("id", "disbox"), attr("style", "display: inline-flex")], [range("dis", [attr("min", "0"), attr("max", "10"), attr("value", "3"), attr("disabled", "")])]),
			logged("dr", [attr("min", "0"), attr("max", "10"), attr("value", "3")]),
			el("button", [attr("id", "z")], [text("z")]),
		],
	)
