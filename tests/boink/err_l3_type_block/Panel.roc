import html.Html exposing [el, on_click, on_input, scope, text]
import core.View

## A type block with a wrong label (`cuont`) and a write outside its scope (`count`
## under the scope `note`): boink check reports both at the place of their use (L1b).
Panel :: [].{
	Model : { count : I64, note : Str }

	view : View(Panel.Model)
	view =
		el(
			"div",
			[],
			[
				el("button", [on_click(|m| { ..m, count: m.count + 1 }).writes("cuont")], [text("+")]),
				scope("note", note_input),
			],
		)

	note_input : View(Panel.Model)
	note_input = el("input", [on_input(|v, m| { ..m, count: v.count_utf8_bytes().to_i64_wrap() })], [])
}
