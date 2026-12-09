app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text_of]
import core.View
import core.Ctx

# The fields of behavior.md's cases. "Refuses" means: a text with an x (or, when locked by F8, any
# change of a box or radio) leaves the model as it was.
Model : {
	no : Str,
	ta : Str,
	up : Str,
	strip : Str,
	late : Str,
	mute : Str,
	free : Str,
	wrap : Str,
	gone : Str,
	shown : Bool,
	a : Str,
	pair : Str,
	locked : Bool,
	b1 : Bool,
	b2 : Bool,
	b3 : Bool,
	b4 : Bool,
	b6 : Bool,
	pick : Str,
	other : Str,
	rows : I64,
	fix : Str,
	slow : Str,
	num : I64,
	count : I64,
	lw : Str,
	open : Bool,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { no: "", ta: "", up: "", strip: "", late: "", mute: "", free: "", wrap: "", gone: "", shown: True, a: "", pair: "", locked: False, b1: False, b2: False, b3: False, b4: False, b6: False, pick: "r1", other: "s1", rows: 0, fix: "abc", slow: "", num: 0, count: 0, lw: "", open: False }

keys : Str, Model -> Model
keys = |k, m|
	match k {
		"F2" => { ..m, no: "EXT" }
		"F7" => { ..m, up: "EXT" }
		"F6" => { ..m, b1: True }
		"F8" => { ..m, locked: !m.locked }
		_ => m
	}

radio : Str -> View(Model)
radio = |c|
	el("input", [attr("id", c), attr("type", "radio"), attr("name", "pick"), Html.bool_of("checked", |m| m.pick == c), Html.on("change", |_v, m| if (m.locked) m else { ..m, pick: c })], [])

view : View(Model)
view =
	el(
		"div",
		[Html.on_key(|e, m| keys(e.key, m))],
		[
			el("input", [attr("id", "no"), Html.prop_of("value", |m| m.no), Html.on_input(|v, m| if (v.contains("x")) m else { ..m, no: v })], []),
			el("textarea", [attr("id", "ta"), Html.prop_of("value", |m| m.ta), Html.on_input(|v, m| if (v.contains("x")) m else { ..m, ta: v })], []),
			el("input", [attr("id", "up"), Html.prop_of("value", |m| m.up), Html.on_input(|v, m| { ..m, up: v.with_ascii_uppercased() })], []),
			el("input", [attr("id", "strip"), Html.prop_of("value", |m| m.strip), Html.on_input(|v, m| { ..m, strip: Str.join_with(v.split_on("x"), "") })], []),
			el("input", [attr("id", "late"), Html.prop_of("value", |m| m.late), Html.on("change", |v, m| if (v.contains("x")) m else { ..m, late: v })], []),
			el("input", [attr("id", "mute"), Html.prop_of("value", |m| m.mute)], []),
			el("input", [attr("id", "free"), Html.on_input(|v, m| if (v.contains("x")) m else { ..m, free: v })], []),
			el("div", [Html.on("input", |v, m| if (v.contains("x")) m else { ..m, wrap: v })], [el("input", [attr("id", "wrap"), Html.prop_of("value", |m| m.wrap)], [])]),
			el("div", [], [Html.show(|m| m.shown, el("input", [attr("id", "gone"), Html.prop_of("value", |m| m.gone), Html.on_input(|v, m| if (v.contains("x")) { ..m, shown: False } else { ..m, gone: v })], []))]),
			el("input", [attr("id", "a"), Html.prop_of("value", |m| m.a), Html.on_input(|v, m| { ..m, a: v })], []),
			el("input", [attr("id", "pair"), Html.prop_of("value", |m| m.pair), Html.on_input(|v, m| if (v.contains("x")) { ..m, a: "PAIR" } else { ..m, pair: v })], []),
			el("input", [attr("id", "b1"), attr("type", "checkbox"), Html.bool_of("checked", |m| m.b1), Html.on("change", |v, m| if (m.locked) m else { ..m, b1: v == "true" })], []),
			el("input", [attr("id", "b2"), attr("type", "checkbox"), Html.bool_of("checked", |m| m.b2), Html.on_click(|m| if (m.locked) m else { ..m, b2: !m.b2 })], []),
			# fix refuses every edit. slow: only a task, 150 ms later, writes the text. num: a number.
			# count: the handler writes something else. lw: `change` writes it, a handler around it gets `input`.
			el("input", [attr("id", "fix"), Html.prop_of("value", |m| m.fix), Html.on_input(|_v, m| m)], []),
			el("input", [attr("id", "slow"), Html.prop_of("value", |m| m.slow), Html.on_input_latest("slow", |_v, m| m, |v, io| {
				io.sleep!(150)?
				io.write!(|m| { ..m, slow: v })
				Ok({})
			})], []),
			el("input", [attr("id", "num"), Html.prop_of("value", |m| m.num.to_str()), Html.on_input(|v, m| match I64.from_str(v) {
				Ok(n) => { ..m, num: n }
				Err(_) => m
			})], []),
			el("input", [attr("id", "count"), Html.prop_of("value", |_m| ""), Html.on_input(|_v, m| { ..m, count: m.count + 1 })], []),
			el("div", [Html.on("input", |_v, m| { ..m, count: m.count + 1 })], [el("input", [attr("id", "lw"), Html.prop_of("value", |m| m.lw), Html.on("change", |v, m| { ..m, lw: v })], [])]),
			el("details", [attr("id", "det"), Html.bool_of("open", |m| m.open), Html.on_click(|m| m)], [el("summary", [attr("id", "sum")], [Html.text("sum")]), Html.text("body")]),
			# b3: only the element around it has a click handler; b4: a change handler.
			el("div", [attr("id", "row"), Html.on_click(|m| { ..m, rows: m.rows + 1 })], [el("input", [attr("id", "b3"), attr("type", "checkbox"), Html.bool_of("checked", |m| m.b3)], [])]),
			el("div", [Html.on("change", |v, m| if (m.locked) m else { ..m, b4: v == "true" })], [el("input", [attr("id", "b4"), attr("type", "checkbox"), Html.bool_of("checked", |m| m.b4)], [])]),
			# b5: no hole, b6: no handler.
			el("input", [attr("id", "b5"), attr("type", "checkbox"), Html.on("change", |_v, m| m)], []),
			el("input", [attr("id", "b6"), attr("type", "checkbox"), Html.bool_of("checked", |m| m.b6)], []),
			radio("r1"),
			radio("r2"),
			radio("r3"),
			# Another group, and a radio of it with no hole and no handler.
			el("input", [attr("id", "s1"), attr("type", "radio"), attr("name", "other"), Html.bool_of("checked", |m| m.other == "s1")], []),
			el("input", [attr("id", "s2"), attr("type", "radio"), attr("name", "other")], []),
			el("p", [attr("id", "m")], [text_of(|m| "${m.no}|${m.ta}|${m.up}|${m.strip}|${m.late}|${m.mute}|${m.free}|${m.wrap}|${m.gone}|${m.a}|${m.pair}")]),
			el("p", [attr("id", "n")], [text_of(|m| "${m.pick}|${m.rows.to_str()}")]),
		],
	)
