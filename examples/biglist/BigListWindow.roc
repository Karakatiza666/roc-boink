import html.Html exposing [attr, class, el, text, text_of]
import core.View
import core.Lens
import core.Attr

## The windowed list of the Blitz app (blitz.roc; the Blitz host has no lazy each yet): a long list with culling (`Html.each_window`, docs/gpu/blitz-design.md 8.4), shared by
## the desktop app (blitz.roc,
## tests/blitz/m5). Two windows over one list of N rows: `#list`, zebra-striped with plain
## CSS `:nth-child(even)`, rows with a checkbox and a text field; `#tw`, striped with
## Tailwind's `odd:` and `even:` (tw.css, from biglist.css). Rows are 24 px high.
BigListWindow :: [].{
	Row : { id : U64, label : Str, done : Bool, note : Str }

	Model : { rows : List(BigListWindow.Row), win : Html.ListWindow, tw : Html.ListWindow, plain : Bool }

	## A model with `n` rows; `plain`: the rows in a plain `each`, every row mounted (the
	## baseline of the culling measurement, tests/blitz/m5/README.md).
	init : U64, Bool -> BigListWindow.Model
	init = |n, plain| {
		plain,
		rows: (0.U64..<n).iter().map(|i| { id: i, label: "Row ${i.to_str()}", done: Bool.False, note: "" }).collect(),
		win: Html.list_window(24, 240),
		tw: Html.list_window(24, 120),
	}

	## The view, with `tw` (Tailwind's output) in a `style` element.
	view : Str -> View(BigListWindow.Model)
	view = |tw_css|
		el(
			"div",
			[attr("id", "biglist")],
			[
				el("style", [], [text(css)]),
				el("style", [], [text(tw_css)]),
				el("p", [attr("id", "status")], [text_of(status)]),
				Html.show(|m| !m.plain, Html.each_window([attr("id", "list")], rows_lens, key, win_lens, row_view)),
				Html.show(|m| !m.plain, Html.each_window([attr("id", "tw"), class("h-30 overflow-y-auto border")], rows_lens, key, tw_lens, tw_row)),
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

rows_lens : Lens(BigListWindow.Model, List(BigListWindow.Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

win_lens : Lens(BigListWindow.Model, Html.ListWindow)
win_lens = Lens.new(|m| m.win, |m, f| { ..m, win: f(m.win) })

tw_lens : Lens(BigListWindow.Model, Html.ListWindow)
tw_lens = Lens.new(|m| m.tw, |m, f| { ..m, tw: f(m.tw) })

key : BigListWindow.Row -> Str
key = |r| r.id.to_str()

status : BigListWindow.Model -> Str
status = |m| {
	done = m.rows.count_if(|r| r.done)
	focus = if (m.win.focus == "") "-" else m.win.focus
	"${m.rows.len().to_str()} rows; ${done.to_str()} done; focus ${focus}"
}

row_view : View(BigListWindow.Row)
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

tw_row : View(BigListWindow.Row)
tw_row = el("div", [attr_id("t"), class("h-6 px-1 odd:bg-amber-100 even:bg-sky-100")], [text_of(|r| r.label)])

attr_id : Str -> Attr(BigListWindow.Row)
attr_id = |prefix| Html.attr_of("id", |r| "${prefix}${r.id.to_str()}")
