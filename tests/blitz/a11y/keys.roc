app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# KB10 and KB8 in a real window, with real keys (check.py check_keys). The first of two fields
# with `autofocus` has the focus when the window opens, so the first key goes to it. The arrow
# keys move through the radio group and check the radio button they reach. DF3: the range is a
# slider with AT-SPI's Value interface; setting its value and a key move it, and the model follows.
# DF1: the select is a combo box; Space opens its list (a list box of list items, the chosen one
# selected), Down moves the selection, Return chooses it, and the model follows.
Model : { name : Str, size : Str, volume : Str, fruit : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", size: "none", volume: "4", fruit: "cherry" }

fruit = |label| el("option", [attr("value", label)], [text(label)])

size = |label| el("input", [attr("type", "radio"), attr("name", "size"), attr("aria-label", label), Html.on("change", |_, m| { ..m, size: label })], [])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("input", [attr("aria-label", "Name"), attr("autofocus", ""), Html.on_input(|v, m| { ..m, name: v })], []),
			el("input", [attr("aria-label", "Other"), attr("autofocus", "")], []),
			size("Small"),
			size("Medium"),
			size("Large"),
			el(
				"input",
				[
					attr("type", "range"),
					attr("aria-label", "Volume"),
					attr("min", "0"),
					attr("max", "10"),
					attr("step", "2"),
					Html.prop_of("value", |m| m.volume),
					Html.on_input(|v, m| { ..m, volume: v }),
				],
				[],
			),
			el(
				"select",
				[attr("aria-label", "Fruit"), Html.prop_of("value", |m| m.fruit), Html.on("change", |v, m| { ..m, fruit: v })],
				[fruit("apple"), fruit("cherry"), fruit("date")],
			),
			el("p", [], [text_of(|m| "name ${m.name} size ${m.size} volume ${m.volume} fruit ${m.fruit}")]),
		],
	)
