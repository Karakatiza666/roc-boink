app [Model, init!, ops, view] {
	pf: platform "../platforms/shpadoinkle/main.roc",
	random: "https://github.com/niclas-ahden/roc-prng/releases/download/0.4.0/C3JpBYoPwC9SN5aweoh1Dux2K3iy4vfMTdAsWooE1HF5.tar.zst",
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
}

import html.Html exposing [attr, class, class_of, each_sel, el, on_click, on_click_remove, on_click_select, on_edit, text, text_of]
import core.View
import core.Attr
import core.Lens
import core.Ctx
import core.Template
import random.Random

# The js-framework-benchmark table app on the block host, for
# scripts/bench.mjs  (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 8.4). The Joy
# entry is reference/joy/tests/apps/jsbench_keyed.roc: same rows, labels, seed,
# ids and DOM. As in Joy, the model keeps the selected id. The rows are an
# `each_sel` (6.6): a click on a label writes the selection, and only the old
# and the new selected row refresh. The selection is the row key ("" for none).
# Append, swap and update are edits of the list (`on_edit`, docs/SHPADOINKLE_WRITES.md
# 3.4): a host with read sets mounts the new rows, moves two, or refreshes every 10th,
# with no keys call for the list. Create and clear keep no row.
Row : { id : U64, label : Str }

Model : { rows : List(Row), selected : Str, next_id : U64, seed : Random.Seed }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { rows: [], selected: "", next_id: 1, seed: Random.seed(42) }

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

selected_lens : Lens(Model, Str)
selected_lens = Lens.new(|m| m.selected, |m, f| { ..m, selected: f(m.selected) })

key : Row -> Str
key = |r| r.id.to_str()

create : Model, U64 -> Model
create = |model, count| {
	(rows, seed) = build(count, model.next_id, model.seed)
	{ rows, selected: "", next_id: model.next_id + count, seed }
}

append : Str, Model -> Html.Edit(Model, Row)
append = |_, model| {
	(rows, seed) = build(1000, model.next_id, model.seed)
	Append({ ..model, next_id: model.next_id + 1000, seed }, rows)
}

update_10th : Str, Model -> Html.Edit(Model, Row)
update_10th = |_, model| {
	ix = (0..<((model.rows.len() + 9) // 10)).iter().fold([], |acc, i| acc.append(i * 10))
	Update(model, ix, |row| { ..row, label: "${row.label} !!!" })
}

swap : Str, Model -> Html.Edit(Model, Row)
swap = |_, model| if model.rows.len() > 998 Swap(model, 1, 998) else Keep(model)

clear : Model -> Model
clear = |model| { ..model, rows: [], selected: "" }

build : U64, U64, Random.Seed -> (List(Row), Random.Seed)
build = |count, start_id, seed0|
	(0..<count).iter().fold(
		(List.with_capacity(count), seed0),
		|(rows, s), i| {
			(label, s1) = make_label(s)
			(rows.append({ id: start_id + i, label }), s1)
		},
	)

# "adjective colour noun" from three PRNG draws, as in the Joy entry.
make_label : Random.Seed -> (Str, Random.Seed)
make_label = |seed0| {
	(adjective, seed1) = pick(adjectives, seed0)
	(colour, seed2) = pick(colours, seed1)
	(noun, seed3) = pick(nouns, seed2)
	("${adjective} ${colour} ${noun}", seed3)
}

pick : List(Str), Random.Seed -> (Str, Random.Seed)
pick = |words, seed0| {
	(index, seed1) = seed0.u64_below(words.len())
	(words.get(index) ?? "", seed1)
}

adjectives : List(Str)
adjectives = ["pretty", "large", "big", "small", "tall", "short", "long", "handsome", "plain", "quaint", "clean", "elegant", "easy", "angry", "crazy", "helpful", "mushy", "odd", "unsightly", "adorable", "important", "inexpensive", "cheap", "expensive", "fancy"]

colours : List(Str)
colours = ["red", "yellow", "blue", "green", "pink", "brown", "purple", "brown", "white", "black", "orange"]

nouns : List(Str)
nouns = ["table", "chair", "house", "bbq", "desk", "car", "pony", "cookie", "sandwich", "burger", "pizza", "mouse", "keyboard"]

# The op list of the view, for the hosts with read sets (scripts/l3-sets.sh).
ops : (U32 -> Ctx(Model)) -> Template(Model)
ops = |cx| Template.lower(view, cx)

view : View(Model)
view =
	el(
		"div",
		[attr("id", "main")],
		[
			el(
				"div",
				[class("container")],
				[
					el(
						"div",
						[class("jumbotron")],
						[
							el(
								"div",
								[class("row")],
								[
									el("div", [class("col-md-6")], [el("h1", [], [text("Shpadoinkle")])]),
									el(
										"div",
										[class("col-md-6")],
										[
											el(
												"div",
												[class("row")],
												[
													action("run", "Create 1,000 rows", on_click(|m| create(m, 1000))),
													action("runlots", "Create 10,000 rows", on_click(|m| create(m, 10000))),
													action("add", "Append 1,000 rows", on_edit(rows_lens, "click", append).writes("=rows next_id seed").keeps_items()),
													action("update", "Update every 10th row", on_edit(rows_lens, "click", update_10th).writes("=rows")),
													action("clear", "Clear", on_click(clear)),
													action("swaprows", "Swap Rows", on_edit(rows_lens, "click", swap).writes("=rows").keeps_items()),
												],
											),
										],
									),
								],
							),
						],
					),
					el("table", [class("table table-hover table-striped test-data")], [el("tbody", [attr("id", "tbody")], [each_sel(rows_lens, key, selected_lens, row)])]),
					el("span", [class("preloadicon glyphicon glyphicon-remove"), attr("aria-hidden", "true")], []),
				],
			),
		],
	)

action : Str, Str, Attr(Model) -> View(Model)
action = |id, label, handler|
	el(
		"div",
		[class("col-sm-6 smallpad")],
		[el("button", [attr("type", "button"), class("btn btn-primary btn-block"), attr("id", id), handler], [text(label)])],
	)

row : View(Html.Sel(Row))
row =
	el(
		"tr",
		[class_of(|r| if r.selected() "danger" else "")],
		[
			el("td", [class("col-md-1")], [text_of(|r| r.item().id.to_str())]),
			el("td", [class("col-md-4")], [el("a", [class("lbl"), on_click_select({})], [text_of(|r| r.item().label)])]),
			el(
				"td",
				[class("col-md-1")],
				[el("a", [class("remove"), on_click_remove({})], [el("span", [class("remove glyphicon glyphicon-remove"), attr("aria-hidden", "true")], [])])],
			),
			el("td", [class("col-md-6")], []),
		],
	)
