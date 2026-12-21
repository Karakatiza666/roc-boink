import html.Html exposing [el, on_click, on_input, scope, text]
import core.View

## A part of the view in a type block (as examples/biglist_l3/BigList.roc): boink check
## gives its definitions the place of their use (L1b), here the scopes `left` and `right`.
Panel :: [].{
	Model : { count : I64, note : Str }

	view : View(Panel.Model)
	view =
		el(
			"div",
			[],
			[
				el("button", [on_click(|m| { ..m, count: m.count + 1 }).writes("count")], [text("+")]),
				scope("note", note_input),
			],
		)

	note_input : View(Panel.Model)
	note_input = el("input", [on_input(|v, m| { ..m, note: v })], [])
}
