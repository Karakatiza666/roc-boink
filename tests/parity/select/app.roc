app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# DF1: `<select>` (tests/parity/specs/select.scm), one app on the web and Blitz hosts. `#fruit`
# has its value from the model, which its `change` sets, as `bind:value` does, and a disabled
# option; `#ev` logs its `input` and `change` with the event data, and has groups, one of them
# disabled; `#none` starts with a value no option has; `#dis` is disabled. Each select is on a
# line of its own. (`bind:value` over `{#each}` options in a template, in either mount order:
# tests/blitz/select/mount.scm.)
Model : { fruit : Str, none : Str, log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { fruit: "a", none: "zz", log: "" }

add = |m, entry| { ..m, log: if (m.log == "") entry else "${m.log} ${entry}" }

option = |value, label, attrs| el("option", attrs.concat([attr("value", value)]), [text(label)])

line = |kid| el("div", [], [kid])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			line(
				el(
					"select",
					[attr("id", "fruit"), Html.prop_of("value", |m| m.fruit), Html.on("change", |v, m| { ..m, fruit: v })],
					[
						option("a", "apple", []),
						option("b", "banana", [attr("disabled", "")]),
						option("c", "cherry", []),
						option("cr", "cranberry", []),
						option("d", "date", []),
					],
				),
			),
			el("p", [attr("id", "fruitm")], [text_of(|m| m.fruit)]),
			line(
				el(
					"select",
					[attr("id", "ev"), Html.on("input", |v, m| add(m, "input(${v})")), Html.on("change", |v, m| add(m, "change(${v})"))],
					[
						el("optgroup", [attr("label", "Red")], [option("r1", "cherry", []), option("r2", "red currant", [])]),
						el("optgroup", [attr("label", "Old"), attr("disabled", "")], [option("o1", "quince", [])]),
						option("d", "date", []),
					],
				),
			),
			el("p", [attr("id", "log")], [text_of(|m| if (m.log == "") "none" else m.log)]),
			el("button", [attr("id", "clear"), Html.on_click(|m| { ..m, log: "" })], [text("clear")]),
			line(
				el(
					"select",
					[attr("id", "none"), Html.prop_of("value", |m| m.none), Html.on("change", |v, m| { ..m, none: v })],
					[option("x", "x-ray", []), option("y", "yankee", [])],
				),
			),
			el("p", [attr("id", "nonem")], [text_of(|m| m.none)]),
			line(el("select", [attr("id", "dis"), attr("disabled", "")], [el("option", [], [text("off")])])),
			el("button", [attr("id", "out")], [text("out")]),
		],
	)
