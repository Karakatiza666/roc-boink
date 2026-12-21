import html.Html exposing [attr, class, el, text, text_of]
import core.View
import core.Lens
import core.Attr
import core.Lazy

## A long list with culling (`Html.each_lazy`, docs/gpu/blitz-design.md 8.4), shared by
## the web app (app.roc, tests/e2e/biglist_l3_test.roc) and the desktop app (blitz.roc,
## tests/blitz/m5). Two lazy lists over one list of N rows: `#list`, zebra-striped with plain
## CSS `:nth-child(even)`, rows with a checkbox and a text field; `#tw`, striped with
## Tailwind's `odd:` and `even:` (tw.css, from biglist.css). Rows are 24 px high.
BigList :: [].{
	Row : { id : U64, label : Str, done : Bool, note : Str }

	Model : { rows : List(BigList.Row), shown : Lazy.Shown, plain : Bool }

	## A model with `n` rows; `plain`: the rows in a plain `each`, every row mounted (the
	## baseline of the culling measurement, tests/blitz/m5/README.md).
	init : U64, Bool -> BigList.Model
	init = |n, plain| {
		plain,
		rows: (0.U64..<n).iter().map(|i| { id: i, label: "Row ${i.to_str()}", done: Bool.False, note: "" }).collect(),
		shown: { start: 0, end: 0, len: 0, pinned: Err(None) },
	}

	## The view, with `tw` (Tailwind's output) in a `style` element.
	view : Str -> View(BigList.Model)
	view = |tw_css|
		el(
			"div",
			[attr("id", "biglist")],
			[
				el("style", [], [text(css)]),
				el("style", [], [text(tw_css)]),
				el("p", [attr("id", "status")], [text_of(status)]),
				Html.show(|m| !m.plain, el("div", [attr("id", "list")], [Html.each_lazy(rows_lens, key, Lazy.{ initial: 15, on_range: |r, m| { ..m, shown: r } }, row_view)])),
				Html.show(|m| !m.plain, el("div", [attr("id", "tw"), class("h-30 overflow-y-auto border")], [Html.each_lazy(rows_lens, key, Lazy.{ initial: 8 }, tw_row)])),
				Html.show(|m| m.plain, el("div", [attr("id", "list")], [Html.each(rows_lens, key, row_view)])),
			],
		)
}

css : Str
css =
	\\body { margin: 0; font-size: 12px; line-height: 16px; }
	\\#status { margin: 4px 8px; height: 16px; }
	\\#list { height: 240px; overflow-y: auto; margin: 0 8px; border: 1px solid rgb(160, 160, 160); }
	\\#list > .row { height: 24px; box-sizing: border-box; display: flex; align-items: center; gap: 6px; padding: 0 4px; background: rgb(255, 255, 255); }
	\\#list > .row:nth-child(even) { background: rgb(220, 232, 255); }
	\\#list > .row.done .label { text-decoration: line-through; }
	\\#list .label { width: 90px; }
	\\#list .note { height: 18px; width: 120px; font-size: 12px; padding: 0 2px; }
	\\#tw { margin: 8px; }

rows_lens : Lens(BigList.Model, List(BigList.Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

key : BigList.Row -> Str
key = |r| r.id.to_str()

status : BigList.Model -> Str
status = |m| {
	done = m.rows.count_if(|r| r.done)
	focus = match m.shown.pinned {
		Ok(p) => p.to_str()
		Err(None) => "-"
	}
	"${m.rows.len().to_str()} rows; ${done.to_str()} done; focus ${focus}"
}

row_view : View(BigList.Row)
row_view =
	el(
		"div",
		[attr_id("r"), Html.class_of(|r| if (r.done) "row done" else "row")],
		[
			el("input", [attr("type", "checkbox"), class("done"), Html.bool_of("checked", |r| r.done), Html.on("change", |v, r| { ..r, done: v == "true" })], []),
			el("span", [class("label")], [text_of(|r| r.label)]),
			el("input", [class("note"), attr("placeholder", "note"), Html.prop_of("value", |r| r.note), Html.on_input(|v, r| { ..r, note: v })], []),
		],
	)

tw_row : View(BigList.Row)
tw_row = el("div", [attr_id("t"), class("h-6 px-1 odd:bg-amber-100 even:bg-sky-100")], [text_of(|r| r.label)])

attr_id : Str -> Attr(BigList.Row)
attr_id = |prefix| Html.attr_of("id", |r| "${prefix}${r.id.to_str()}")
