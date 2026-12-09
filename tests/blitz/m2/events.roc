app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx
import pf.Desktop

# Milestone M2: the event router on a real Blitz document (events.txt). Every handler
# notes what it got in `log`: focus "true"/"false", blur, the `change` of a text field on
# commit (blur, Enter), `submit` from Enter and from a submit button, keydown data, a
# document key subscription (`Html.on_key_down`), checkbox `change` through a label,
# dblclick, mouseenter/mouseleave/pointerdown, `scroll` of an overflowing box (wheel), and
# an `every` timer that unsubscribes itself after three ticks, a window `resize`, and a
# `<link>`ed stylesheet served from the embedded assets.
Model : { log : List(Str), name : Str, ticks : U64, scrolled : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	# A stylesheet the view links (`<link rel=stylesheet href=extra.css>`): an embedded asset.
	Desktop.add_assets!([Sheet.{ name: "extra.css", bytes: Str.to_utf8("#linked { display: none }") }])
	{ log: [], name: "", ticks: 0, scrolled: False }
}

## An embedded asset (`Desktop.add_assets!` takes anything with `name` and `bytes`).
Sheet := { name : Str, bytes : List(U8) }.{
	name : Sheet -> Str
	name = |Sheet.{ name: n, .. }| n

	bytes : Sheet -> List(U8)
	bytes = |Sheet.{ bytes: b, .. }| b
}

note : Model, Str -> Model
note = |m, line| { ..m, log: m.log.append(line) }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el(
				"form",
				[attr("id", "f"), Html.on_submit(|v, m| note(m, "submit ${v}"))],
				[
					el(
						"input",
						[
							attr("id", "name"),
							Html.prop_of("value", |m| m.name),
							Html.on_input(|v, m| { ..m, name: v }),
							Html.on("change", |v, m| note(m, "change ${v}")),
							Html.on("focus", |v, m| note(m, "focus ${v}")),
							Html.on("blur", |v, m| note(m, "blur ${v}")),
							Html.on_key(|e, m| note(m, "keydown ${e.key}")),
						],
						[],
					),
					el("button", [attr("id", "go")], [text("Go")]),
				],
			),
			el(
				"label",
				[attr("id", "agree-label")],
				[el("input", [attr("id", "agree"), attr("type", "checkbox"), Html.on("change", |v, m| note(m, "agree ${v}"))], []), text("Agree")],
			),
			el("button", [attr("id", "dbl"), attr("type", "button"), Html.on_dblclick(|m| note(m, "dblclick"))], [text("Double")]),
			el(
				"span",
				[attr("id", "hoverme"), Html.on("mouseenter", |_, m| note(m, "enter")), Html.on("mouseleave", |_, m| note(m, "leave")), Html.on("pointerdown", |_, m| note(m, "down"))],
				[text("Hover")],
			),
			el(
				"div",
				[attr("id", "box"), attr("style", "height: 40px; overflow: auto"), Html.on("scroll", |_, m| { ..m, scrolled: True })],
				[el("div", [attr("style", "height: 400px")], [text("tall")])],
			),
			el("link", [attr("rel", "stylesheet"), attr("href", "extra.css")], []),
			el("p", [attr("id", "linked")], [text("hidden by extra.css")]),
			el("p", [attr("id", "scrolled")], [text_of(|m| if (m.scrolled) "scrolled" else "")]),
			Html.keyboard("keydown", ["Enter", "Escape"], Bool.False, |k, m| note(m, "doc ${k.key} ${k.code} primary=${Str.inspect(k.mods.primary)}")),
			Html.on_window("resize", |_, m| note(m, "resize")),
			Html.show(|m| m.ticks < 3, Html.every(20, |_, m| { ..m, ticks: m.ticks + 1 })),
			el("p", [attr("id", "ticks")], [text_of(|m| m.ticks.to_str())]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, "|"))]),
		],
	)
