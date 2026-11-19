app [Model, init!, view] {
	pf: platform "../platforms/shpadoinkle/main.roc",
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
}

import html.Html exposing [attr, class, class_of, each, each_sel, el, focus, focus_keyed, on_click, on_click_at, on_click_await, on_click_list, on_click_remove, on_click_select, on_click_with, on_input_at, on_port, show, switch, text, text_of]
import core.View
import core.Lens
import core.Ctx

# A test app for the review of the block host (tests/e2e/stress_test.roc):
# items with a selection, a `switch` as the item (its anchor is the first node
# of the item), nested `each`, `show`, a port subscription and a timer reply in
# each item, and a second plain `each` over the same rows. The test clicks the
# buttons in a random order, then checks the render law, the live blocks and
# the live heap after the rows are cleared.
Row : { id : Str, n : I64, tags : List(Str), tn : U64, open : Bool, pings : U64 }

Model : { rows : List(Row), sel : Str, next : U64, on : Bool, mode : Str, a : I64, b : I64, note : Str }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { rows: [0, 1, 2].map(new_row), sel: "", next: 3, on: Bool.True, mode: "a", a: 0, b: 0, note: "" }

new_row : U64 -> Row
new_row = |i| { id: "r${i.to_str()}", n: 0, tags: ["t${i.to_str()}", "u${i.to_str()}"], tn: 0, open: i % 2 == 0, pings: 0 }

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

sel_lens : Lens(Model, Str)
sel_lens = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) })

note_lens : Lens(Model, Str)
note_lens = Lens.new(|m| m.note, |m, f| { ..m, note: f(m.note) })

tags_lens : Lens(Row, List(Str))
tags_lens = Lens.new(|r| r.tags, |r, f| { ..r, tags: f(r.tags) })

n_lens : Lens(Row, I64)
n_lens = Lens.new(|r| r.n, |r, f| { ..r, n: f(r.n) })

# The part of a row with no selection: nested `each`, `show`, a quiet write.
row_body : View(Row)
row_body =
	el(
		"span",
		[],
		[
			show(|r| r.open, el("i", [], [text("open")])),
			el("span", [], [each(tags_lens, |t| t, el("b", [class("tag"), on_click_remove({})], [text_of(|t| t)]))]),
			el("button", [class("addtag"), on_click(|r| { ..r, tags: r.tags.append("${r.id}-${r.tn.to_str()}"), tn: r.tn + 1 })], [text("+tag")]),
			el("button", [class("ten"), on_click_at(n_lens, |n| n + 10)], [text("+10")]),
		],
	)

# The item is a `switch`: the item block starts with a slot anchor.
row_view : View(Html.Sel(Row))
row_view = switch(|w| if w.item().n % 2 == 0 "even" else "odd", row_branch)

row_branch : Str -> View(Html.Sel(Row))
row_branch = |key|
	el(
		"li",
		[class_of(|w| if w.selected() "sel ${key}" else key)],
		[
			text_of(|w| "${w.item().id}:${w.item().n.to_str()}:${w.item().pings.to_str()}"),
			el("button", [class("inc"), on_click(|w| w.map(|r| { ..r, n: r.n + 1 }))], [text("+")]),
			el("button", [class("del"), on_click_remove({})], [text("x")]),
			el("button", [class("pick"), on_click_select({})], [text("pick")]),
			el("button", [class("open"), on_click(|w| w.map(|r| { ..r, open: !r.open }))], [text("open")]),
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
			# Effects with replies to the item: HTTP, a debounce (a new one drops the old reply), a digest, a task.
			el(
				"button",
				[
					class("fx"),
					on_click_with(
						|w, ctx| {
							id = Html.Sel.item(w).id
							ctx.get!("/quote", |r| |v| v.map(|x| { ..x, n: x.n + (if r.is_ok() 1000 else 2000) }))
							ctx.debounce!("d-${id}", 20, |v| v.map(|x| { ..x, n: x.n + 7 }))
							ctx.digest!(Sha256, id.to_utf8(), |h| |v| v.map(|x| { ..x, n: x.n + h.len().to_i64_wrap() }))
							w
						},
					),
				],
				[text("fx")],
			),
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
			focus(Html.Sel.lens({}), row_body),
			on_port("ping", |_, w| w.map(|r| { ..r, pings: r.pings + 1 })),
		],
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
		el("em", [], [text_of(|m| "mode b ${m.rows.len().to_str()}"), on_port("ping", |_, m| { ..m, a: m.a + 1 })])
	}

counter : Str -> View(I64)
counter = |name| el("button", [attr("id", name), on_click(|n| n + 1)], [text_of(|n| "${name}=${n.to_str()}")])

button : Str, (Model -> Model) -> View(Model)
button = |id, f| el("button", [attr("id", id), on_click(f)], [text(id)])

add : Model -> Model
add = |m| { ..m, rows: m.rows.append(new_row(m.next)), next: m.next + 1 }

add_front : Model -> Model
add_front = |m| { ..m, rows: [new_row(m.next)].concat(m.rows), next: m.next + 1 }

# Select the next row with a quiet root write.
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
			button("add", add),
			button("front", add_front),
			button("rev", |m| { ..m, rows: m.rows.rev() }),
			button("rotate", |m| { ..m, rows: m.rows.take_last(1).concat(m.rows.drop_last(1)) }),
			button("drop", |m| { ..m, rows: m.rows.drop_first(1) }),
			button("clear", |m| { ..m, rows: [], sel: "" }),
			button("toggle", |m| { ..m, on: !m.on }),
			button("mode", |m| { ..m, mode: if m.mode == "a" "b" else "a" }),
			el("button", [attr("id", "selnext"), on_click_with(|m, _| { ..m, sel: sel_next(m.sel, m.rows) })], [text("selnext")]),
			el("ul", [], [each_sel(rows_lens, |r| r.id, sel_lens, row_view)]),
			show(|m| m.on, el("div", [attr("id", "plain")], [each(rows_lens, |r| r.id, plain_row)])),
			switch(|m| m.mode, branch),
			focus_keyed("a", Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) }), counter("a")),
			focus_keyed("b", Lens.new(|m| m.b, |m, f| { ..m, b: f(m.b) }), counter("b")),
			el("input", [attr("id", "note"), on_input_at(note_lens, |v, _| v)], []),
			el("p", [attr("id", "sel")], [text_of(|m| m.sel)]),
		],
	)
