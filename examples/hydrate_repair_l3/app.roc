app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, bool_of, each, el, on_click, on_input, prop_of, scope, show, text, text_of]
import core.View
import core.Lens
import core.Ctx

# Hydration that repairs what differs, checks the attributes of adopted elements and keeps what
# the user did to the form controls before the boot (docs/BOINK_CONSOLIDATE.md JF3, HY1, RD1b;
# docs/RECIPES.md recipe 3). scripts/prerender.mjs writes the page render (Html.render, with the
# region markers) as the server would; the specs of examples/hydrate_repair_l3/specs hold the boot
# (serve.mjs `hold`), act on the server's nodes (a fill, a check, a page script of www/index.html
# that adds or changes a node), then let the runtime start. `log` records the delivered events in
# order (J2, J7).
Row : { id : Str, text : Str, v : Str }

Group : { name : Str, tags : List(Str) }

Model : {
	name : Str,
	note : Str,
	agree : Bool,
	pick : Str,
	fruit : Str,
	fruits : List(Str),
	shout : Str,
	quiet : Str,
	after : Str,
	ghost : Bool,
	log : Str,
	count : I64,
	rows : List(Row),
	twins : List(Row),
	groups : List(Group),
	empty : List(Str),
	marks : List(Str),
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	name: "Ada",
	note: "hi",
	agree: Bool.False,
	pick: "small",
	fruit: "kiwi",
	fruits: ["apple", "kiwi", "plum"],
	shout: "",
	quiet: "q",
	after: "",
	ghost: Bool.False,
	log: "",
	count: 0,
	rows: ["a", "b", "c"].map(|t| { id: t, text: t, v: "" }),
	twins: ["1", "2"].map(|t| { id: t, text: "x", v: "" }),
	groups: [{ name: "g1", tags: ["t1", "t2"] }, { name: "g2", tags: ["t3"] }],
	empty: [],
	# Model text that holds the marker text cannot make a marker (M9): the render escapes it.
	marks: ["<!--/boink:each-->", "x<!--boink:each-->y"],
}

lens : (Model -> List(a)), (Model, List(a) -> Model) -> Lens(Model, List(a))
lens = |get, set| Lens.new(get, |m, f| set(m, f(get(m))))

logged : Model, Str -> Model
logged = |m, line| { ..m, log: "${m.log}${line} " }

# A row: its text, and a field of its own (a dirty one in a list, J6).
row : Str -> View(Row)
row = |class| el("li", [], [text_of(|r| r.text), el("input", [attr("class", class), prop_of("value", |r| r.v), on_input(|v, r| { ..r, v })], []), text_of(|r| "=${r.v}")])

view : View(Model)
view =
	el(
		"div",
		[attr("id", "top")],
		[
			el("p", [attr("id", "hello"), attr("class", "card"), attr_of("title", |m| m.name)], [text("Hello, "), text_of(|m| m.name), text("!")]),
			el("input", [attr("id", "name"), prop_of("value", |m| m.name), on_input(|v, m| logged({ ..m, name: v }, "i:name")), Html.on("change", |_, m| logged(m, "c:name"))], []),
			el("textarea", [attr("id", "note"), prop_of("value", |m| m.note), on_input(|v, m| logged({ ..m, note: v }, "i:note")), Html.on("change", |_, m| logged(m, "c:note"))], []),
			el("input", [attr("id", "agree"), attr("type", "checkbox"), bool_of("checked", |m| m.agree), on_input(|v, m| logged({ ..m, agree: v == "true" }, "i:agree")), Html.on("change", |v, m| logged({ ..m, agree: v == "true" }, "c:agree"))], []),
			el("input", [attr("id", "small"), attr("type", "radio"), attr("name", "size"), bool_of("checked", |m| m.pick == "small"), Html.on("change", |_, m| logged({ ..m, pick: "small" }, "c:small"))], []),
			el("input", [attr("id", "large"), attr("type", "radio"), attr("name", "size"), bool_of("checked", |m| m.pick == "large"), Html.on("change", |_, m| logged({ ..m, pick: "large" }, "c:large"))], []),
			# The options are a list: the markers are in the select (M9).
			el("select", [attr("id", "fruit"), prop_of("value", |m| m.fruit), Html.on("change", |v, m| logged({ ..m, fruit: v }, "c:fruit"))], [each(lens(|m| m.fruits, |m, l| { ..m, fruits: l }), |f| f, el("option", [attr_of("value", |f| f)], [text_of(|f| f)]))]),
			# J3: the model takes the text upper-cased, which the field then shows.
			el("input", [attr("id", "shout"), prop_of("value", |m| m.shout), on_input(|v, m| logged({ ..m, shout: v.with_ascii_uppercased() }, "i:shout"))], []),
			# J4: no handler of its own.
			el("input", [attr("id", "quiet"), prop_of("value", |m| m.quiet)], []),
			# J0: no value from the view.
			el("input", [attr("id", "plain"), on_input(|_, m| logged(m, "i:plain"))], []),
			show(|m| m.ghost, el("p", [attr("id", "ghost")], [text("ghost")])),
			el("input", [attr("id", "after"), prop_of("value", |m| m.after), on_input(|v, m| logged({ ..m, after: v }, "i:after"))], []),
			el("button", [attr("id", "inc"), on_click(|m| { ..m, count: m.count + 1 })], [text("+")]),
			el("p", [attr("id", "count")], [text_of(|m| m.count.to_str())]),
			el("p", [attr("id", "log")], [text_of(|m| m.log)]),
			el("p", [attr("id", "model")], [text_of(|m| "${m.name}|${m.note}|${if (m.agree) "on" else "off"}|${m.pick}|${m.fruit}|${m.shout}|${m.quiet}|${m.after}")]),
			el("ul", [attr("id", "rows")], [scope("rows", each(lens(|m| m.rows, |m, l| { ..m, rows: l }), |r| r.id, row("row")))]),
			el("ul", [attr("id", "twins")], [scope("twins", each(lens(|m| m.twins, |m, l| { ..m, twins: l }), |r| r.id, row("twin")))]),
			el("ul", [attr("id", "nest")], [each(lens(|m| m.groups, |m, l| { ..m, groups: l }), |g| g.name, el("li", [], [text_of(|g| g.name), el("ul", [], [each(Lens.new(|g| g.tags, |g, f| { ..g, tags: f(g.tags) }), |t| t, el("li", [], [text_of(|t| t)]))])]))]),
			# A list whose rows are lists: their markers are siblings, paired as a stack (M9).
			el("p", [attr("id", "flat")], [each(lens(|m| m.groups, |m, l| { ..m, groups: l }), |g| g.name, each(Lens.new(|g| g.tags, |g, f| { ..g, tags: f(g.tags) }), |t| t, el("b", [], [text_of(|t| t)])))]),
			el("ul", [attr("id", "empty")], [each(lens(|m| m.empty, |m, l| { ..m, empty: l }), |t| t, el("li", [], [text_of(|t| t)]))]),
			el("button", [attr("id", "add-empty"), on_click(|m| { ..m, empty: m.empty.append("e${m.empty.len().to_str()}") })], [text("add")]),
			el("table", [attr("id", "tab")], [each(lens(|m| m.rows, |m, l| { ..m, rows: l }), |r| r.id, el("tr", [], [el("td", [], [text_of(|r| r.text)])]))]),
			el("div", [attr("id", "forged"), attr_of("title", |m| m.marks.first() ?? "")], [each(lens(|m| m.marks, |m, l| { ..m, marks: l }), |t| t, el("span", [], [text_of(|t| t)]))]),
			# HT1: a template's children are in its content; a hole only on the template (HE1).
			el("template", [attr("id", "tpl"), attr_of("data-n", |m| m.count.to_str())], [el("b", [], [text("static")]), text("tail")]),
		],
	)
