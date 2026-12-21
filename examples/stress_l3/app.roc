app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, class, class_of, each, each_sel, el, focus, on_click, on_click_await, on_click_list, on_click_remove, on_click_select, on_click_with, on_edit, on_input, on_port, scope, show, switch, text, text_of]
import core.View
import core.Lens
import core.Ctx
import core.Http

# A test app for the review of the block host (tests/e2e/stress_l3_test.roc):
# items with a selection, a `switch` as the item (its anchor is the first node
# of the item), nested `each`, `show`, a port subscription and a timer reply in
# each item, and a second plain `each` over the same rows. The test clicks the
# buttons in a random order, then checks the render law, the live blocks and
# the live heap after the rows are cleared.
Row : { id : Str, n : I64, tags : List(Str), tn : U64, open : Bool, pings : U64 }

Model : { rows : List(Row), sel : Str, next : U64, on : Bool, mode : Str, a : I64, b : I64, note : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { rows: [0, 1, 2].map(new_row), sel: "", next: 3, on: True, mode: "a", a: 0, b: 0, note: "" }

new_row : U64 -> Row
new_row = |i| { id: "r${i.to_str()}", n: 0, tags: ["t${i.to_str()}", "u${i.to_str()}"], tn: 0, open: i % 2 == 0, pings: 0 }

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

sel_lens : Lens(Model, Str)
sel_lens = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) })

tags_lens : Lens(Row, List(Str))
tags_lens = Lens.new(|r| r.tags, |r, f| { ..r, tags: f(r.tags) })

# The part of a row with no selection: nested `each`, `show`, item writes. Their labels
# (docs/BOINK_WRITES.md 3.7) name fields of the row (`[].n` is `rows[].n` in the
# scope `/rows` around it) and keep the list of rows: no keys call for either list of the
# rows. The tags are in the scope `[].tags`, so their keys read `rows[].tags`, which the
# writes of other fields miss.
row_body : View(Row)
row_body =
	el(
		"span",
		[],
		[
			show(|r| r.open, el("i", [], [text("open")])),
			el("span", [], [scope("[].tags", each(tags_lens, |t| t, el("b", [class("tag"), on_click_remove({})], [text_of(|t| t)])))]),
			el("button", [class("addtag"), on_click(|r| { ..r, tags: r.tags.append("${r.id}-${r.tn.to_str()}"), tn: r.tn + 1 }).writes("[].tags [].tn")], [text("+tag")]),
			el("button", [class("ten"), on_click(|r| { ..r, n: r.n + 10 }).writes("[].n")], [text("+10")]),
		],
	)

# The item is a `switch`: the item block starts with a slot anchor. Its key and most of
# the row read only the rows (`/rows`, a path from the root); the class of the `li`
# reads the selection, and the pick button writes it.
row_view : View(Html.Sel(Row))
row_view = scope("/rows", switch(|w| if (w.item().n % 2 == 0) "even" else "odd", row_branch))

in_rows : View(a) -> View(a)
in_rows = |v| scope("/rows", v)

row_branch : Str -> View(Html.Sel(Row))
row_branch = |key|
	# Absolute: a branch's names join the scope around its switch (`/rows`, LC1).
	scope(
		"/rows /sel",
		el(
			"li",
			[class_of(|w| if (w.selected()) "sel ${key}" else key)],
			[
				in_rows(text_of(|w| "${w.item().id}:${w.item().n.to_str()}:${w.item().pings.to_str()}")),
				in_rows(el("button", [class("inc"), on_click(|w| w.map(|r| { ..r, n: r.n + 1 })).writes("[].n")], [text("+")])),
				in_rows(el("button", [class("del"), on_click_remove({})], [text("x")])),
				scope("/sel", el("button", [class("pick"), on_click_select({})], [text("pick")])),
				in_rows(el("button", [class("open"), on_click(|w| w.map(|r| { ..r, open: !r.open })).writes("[].open")], [text("open")])),
				in_rows(
					el(
						"button",
						[
							class("slow"),
							on_click_with(
								|w, ctx| {
									ctx.after!(30, |v| v.map(|r| { ..r, n: r.n + 100 }))
									w
								},
							),
						],
						[text("slow")],
					),
				),
				# Effects with replies to the item: HTTP, a debounce (a new one drops the old reply), a digest, a task.
				in_rows(
					el(
						"button",
						[
							class("fx"),
							on_click_with(
								|w, ctx| {
									id = Html.Sel.item(w).id
									ctx.run!(Http.get("/quote").task(Http.response, |r| |v| v.map(|x| { ..x, n: x.n + (if (r.is_ok()) 1000 else 2000) })))
									ctx.debounce!("d-${id}", 20, |v| v.map(|x| { ..x, n: x.n + 7 }))
									ctx.digest!(Sha256, id.to_utf8(), |h| |v| v.map(|x| { ..x, n: x.n + h.len().to_i64_wrap() }))
									w
								},
							),
						],
						[text("fx")],
					),
				),
				in_rows(
					el(
						"button",
						[
							class("nap"),
							on_click_await(
								|aw| {
									aw.sleep!(20)
									|v| v.map(|x| { ..x, n: x.n + 3 })
								},
							),
						],
						[text("nap")],
					),
				),
				in_rows(focus(Html.Sel.lens({}), row_body)),
				in_rows(on_port("ping", |_, w| w.map(|r| { ..r, pings: r.pings + 1 }))),
			],
		),
	)

plain_row : View(Row)
plain_row = el("p", [], [text_of(|r| r.id), el("button", [class("top"), on_click_list(|i, xs| move_top(xs, i))], [text("top")])])

move_top : List(Row), U64 -> List(Row)
move_top = |xs, i|
	match xs.get(i) {
		Ok(x) => [x].concat(xs.drop_at(i))
		Err(_) => xs
	}

branch : Str -> View(Model)
branch = |key|
	if key == "a" {
		el("i", [], [text("mode a")])
	} else {
		el("em", [], [scope("/rows", text_of(|m| "mode b ${m.rows.len().to_str()}")), scope("/a", on_port("ping", |_, m| { ..m, a: m.a + 1 }))])
	}

counter : Str -> View(I64)
counter = |name| el("button", [attr("id", name), on_click(|n| n + 1)], [text_of(|n| "${name}=${n.to_str()}")])

# A root button and the fields its handler writes (its labels, `Attr.writes`).
button : Str, Str, (Model -> Model) -> View(Model)
button = |id, labels, f| el("button", [attr("id", id), on_click(f).writes(labels)], [text(id)])

# A root button whose handler changes the rows by an edit it reports (`on_edit`,
# docs/BOINK_WRITES.md 3.4): a host with read sets applies it to both lists of
# the rows, with no keys call. `labels` name the rows with `=`.
edit_button : Str, Str, (Model -> Html.Edit(Model, Row)) -> View(Model)
edit_button = |id, labels, f| el("button", [attr("id", id), on_edit(rows_lens, "click", |_, m| f(m)).writes(labels)], [text(id)])

add : Model -> Html.Edit(Model, Row)
add = |m| Append({ ..m, next: m.next + 1 }, [new_row(m.next)])

add_front : Model -> Html.Edit(Model, Row)
add_front = |m| Prepend({ ..m, next: m.next + 1 }, [new_row(m.next)])

# The last row to the front.
rotate : Model -> Html.Edit(Model, Row)
rotate = |m| if (m.rows.len() > 1) Move(m, m.rows.len() - 1, 0) else Keep(m)

drop : Model -> Html.Edit(Model, Row)
drop = |m| if (m.rows.is_empty()) Keep(m) else Remove(m, [0])

# Select the next row with a root write of the selection.
sel_next : Str, List(Row) -> Str
sel_next = |cur, rows| {
	ids = rows.map(|r| r.id)
	match ids.find_first_index(|k| k == cur) {
		Ok(at) => ids.get((at + 1) % ids.len()) ?? ""
		Err(_) => ids.first() ?? ""
	}
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			edit_button("add", "=rows next", add),
			edit_button("front", "=rows next", add_front),
			button("rev", "rows", |m| { ..m, rows: m.rows.rev() }),
			edit_button("rotate", "=rows", rotate),
			edit_button("drop", "=rows", drop),
			edit_button("clear", "=rows sel", |m| Clear({ ..m, sel: "" })),
			button("toggle", "on", |m| { ..m, on: !m.on }),
			button("mode", "mode", |m| { ..m, mode: if (m.mode == "a") "b" else "a" }),
			el("button", [attr("id", "selnext"), on_click_with(|m, _| { ..m, sel: sel_next(m.sel, m.rows) }).writes("sel")], [text("selnext")]),
			# A pair scope: the list's keys read `rows`, its selection `sel` (docs/BOINK_WRITES.md 3.1).
			el("ul", [], [scope("rows|sel", each_sel(rows_lens, |r| r.id, sel_lens, row_view))]),
			scope("on", show(|m| m.on, el("div", [attr("id", "plain")], [scope("/rows", each(rows_lens, |r| r.id, plain_row))]))),
			# The key reads the mode; the branches say what they read and write.
			scope("mode", switch(|m| m.mode, branch)),
			scope("a", focus(Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) }), counter("a"))),
			scope("b", focus(Lens.new(|m| m.b, |m, f| { ..m, b: f(m.b) }), counter("b"))),
			el("input", [attr("id", "note"), on_input(|v, m| { ..m, note: v }).writes("note")], []),
			el("p", [attr("id", "sel")], [scope("sel", text_of(|m| m.sel))]),
		],
	)
