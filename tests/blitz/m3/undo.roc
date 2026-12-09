app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# Undo and redo in text fields on a real Blitz document (undo.scm; Blitz patches 0056 and
# 0057, the host's answer mark in ui.rs). Each field has its own history; what its own
# `input` handler, or an ancestor's, makes of an edit is undone with that edit; any other
# write ends the field's history.
Model : {
	inp : Str,
	ta : Str,
	up : Str,
	ups : U64,
	f : Str,
	pair : Str,
	anc : Str,
	tsk : Str,
	bye : Str,
	shown : Bool,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { inp: "", ta: "", up: "", ups: 0, f: "", pair: "", anc: "", tsk: "", bye: "", shown: Bool.True }

# The writes from elsewhere: a keydown handler (no answer to an edit).
keys : Str, Model -> Model
keys = |k, m|
	if k == "F2" {
		{ ..m, inp: "EXT", ta: "EXT" }
	} else if k == "F3" {
		{ ..m, inp: "" }
	} else {
		m
	}

field : Str, Str, (Model -> Str), (Str, Model -> Model) -> View(Model)
field = |tag, id, value, set| el(tag, [attr("id", id), Html.prop_of("value", value), Html.on_input(set)], [])

view : View(Model)
view =
	el(
		"div",
		[attr("id", "undo"), Html.on_key(|e, m| keys(e.key, m))],
		[
			el("style", [], [text("body { margin: 0; font-size: 14px; } input, textarea { display: block; margin: 4px; width: 200px; font-size: 14px; }")]),
			# F4 removes the field, and F4 again puts a new one in its place.
			Html.show(|m| m.shown, field("input", "in", |m| m.inp, |v, m| { ..m, inp: v })),
			field("textarea", "ta", |m| m.ta, |v, m| { ..m, ta: v }),
			# The handler upper-cases: its write answers the edit. `ups` counts its `input` events.
			field("input", "up", |m| m.up, |v, m| { ..m, up: v.with_ascii_uppercased(), ups: m.ups + 1 }),
			# No value hole: the model follows the field.
			el("input", [attr("id", "free"), Html.on_input(|v, m| { ..m, f: v })], []),
			# The handler writes another field too.
			field("input", "pair", |m| m.pair, |v, m| { ..m, pair: v, inp: "PAIR" }),
			# The handler is an ancestor's.
			el(
				"div",
				[attr("id", "outer"), Html.on("input", |v, m| { ..m, anc: v.with_ascii_uppercased() })],
				[el("input", [attr("id", "anc"), Html.prop_of("value", |m| m.anc)], [])],
			),
			# A task the handler starts upper-cases: its write is not the handler's.
			el(
				"input",
				[
					attr("id", "task"),
					Html.prop_of("value", |m| m.tsk),
					Html.on_input_latest(
						"task",
						|s, m| { ..m, tsk: s },
						|s, io| {
							io.write!(|m| { ..m, tsk: s.with_ascii_uppercased() })
							Ok({})
						},
					),
				],
				[],
			),
			# The handler removes its field.
			Html.show(|m| m.bye != "x", field("input", "bye", |m| m.bye, |v, m| { ..m, bye: v })),
			el("p", [attr("id", "model")], [text_of(|m| "${m.inp}|${m.ta}|${m.up}|${m.ups.to_str()}")]),
			Html.keyboard("keydown", ["F4"], Bool.False, |_, m| { ..m, shown: !m.shown }),
		],
	)
