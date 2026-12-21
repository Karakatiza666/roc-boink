app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_input, prop_of, text, text_of]
import core.View
import core.Ctx

# JF1, item 5: the server render (View.render, which scripts/prerender.mjs runs as a server
# does) of fields whose value comes from the model: a textarea's text (also one that starts
# with a line break, which the HTML parser drops, and one with markup in it) and a select's
# chosen option. examples/hydrate_fields_l3/specs/hydrate_fields.scm reads what the browser
# parsed from the server's HTML, before the runtime starts (www/index.html).
Model : { note : Str, lead : Str, markup : Str, cr : Str, empty : Str, fruit : Str, none : Str, pie : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { note: "hello world", lead: "\nlead", markup: "<b>&</textarea>", cr: "\rcr", empty: "", fruit: "kiwi", none: "grape", pie: "kiwi pie" }

option : Str -> View(Model)
option = |v| el("option", [attr("value", v)], [text(v)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("textarea", [attr("id", "note"), prop_of("value", |m| m.note), on_input(|v, m| { ..m, note: v })], []),
			el("textarea", [attr("id", "lead"), prop_of("value", |m| m.lead), on_input(|v, m| { ..m, lead: v })], []),
			el("textarea", [attr("id", "markup"), prop_of("value", |m| m.markup), on_input(|v, m| { ..m, markup: v })], []),
			el("textarea", [attr("id", "cr"), prop_of("value", |m| m.cr), on_input(|v, m| { ..m, cr: v })], []),
			el("textarea", [attr("id", "empty"), prop_of("value", |m| m.empty), on_input(|v, m| { ..m, empty: v })], []),
			el("select", [attr("id", "fruit"), prop_of("value", |m| m.fruit), Html.on("change", |v, m| { ..m, fruit: v })], [option("apple"), option("kiwi"), option("plum")]),
			# No option has the model's value: the server selects none, the parser shows the first.
			el("select", [attr("id", "none"), prop_of("value", |m| m.none), Html.on("change", |v, m| { ..m, none: v })], [option("apple"), option("kiwi")]),
			# Options with no `value` attribute: their text, stripped and collapsed, is their value.
			el("select", [attr("id", "pie"), prop_of("value", |m| m.pie), Html.on("change", |v, m| { ..m, pie: v })], [el("option", [], [text("apple")]), el("optgroup", [attr("label", "g")], [el("option", [], [text("  kiwi \n pie ")])])]),
			el("p", [attr("id", "model")], [text_of(|m| "${m.note}|${m.fruit}")]),
		],
	)
