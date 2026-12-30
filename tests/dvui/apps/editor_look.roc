app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Editor
import core.View
import core.Ctx
import dvui.Dvui
import dvui.Theme

# What a code editor draws (tests/dvui/window/editor.sh compares pictures of it): each colour, the
# three marks with their lines and dots, a tab, a CRLF line end, characters of 2 and 4 bytes, the
# numbers of the lines and the selection. "Dark" changes the theme.
Model : { dark : Bool, selection : Editor.Selection }

main = App.{ init!, view, editor: {} }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { dark: Bool.False, selection: { anchor: 0, caret: 0 } }

# The parts of the text, each with its colour or mark.
Part : [Plain(Str), Word(Editor.Look, Str), Marked([Error, Warning, Info], Str)]

parts : List(Part)
parts = [
	Word(Keyword, "keyword"),
	Plain(" "),
	Word(Type, "TypeName"),
	Plain(" "),
	Word(Function, "function"),
	Plain("\r\n\t"),
	Word(String, "\"string é 😀\""),
	Plain(" "),
	Word(Number, "123456"),
	Plain("\n"),
	Word(Comment, "# comment"),
	Plain(" "),
	Word(Operator, "++--"),
	Plain(" "),
	Word(Constant, "CONSTANT"),
	Plain(" "),
	Word(Rgb(0xcc00cc), "color"),
	Plain("\n"),
	Marked(Error, "an error of the text"),
	Plain("\n\t"),
	Marked(Warning, "a warning of the text"),
	Plain("\n"),
	Marked(Info, "a note about the text"),
	Plain("\n"),
]

Scene : { text : Str, spans : List(Editor.Span), marks : List(Editor.Mark) }

scene : Scene
scene =
	parts.fold(
		{ text: "", spans: [], marks: [] },
		|s, part| {
			start = s.text.count_utf8_bytes()
			match part {
				Plain(t) => { ..s, text: "${s.text}${t}" }
				Word(look, t) => { ..s, text: "${s.text}${t}", spans: s.spans.append({ start, end: start + t.count_utf8_bytes(), look }) }
				Marked(kind, t) => { ..s, text: "${s.text}${t}", marks: s.marks.append({ start, end: start + t.count_utf8_bytes(), kind, message: "message" }) }
			}
		},
	)

view : View(Model)
view = Dvui.window(
	[Dvui.title("Editor"), Dvui.size(340, 240), Dvui.theme_of(|m| if (m.dark) Theme.dark else Theme.light)],
	[
		Dvui.code_editor([
			Dvui.id("src"),
			Dvui.width(Px(310)),
			Dvui.height(Px(160)),
			Dvui.code_of(|_| scene.text),
			Dvui.selection_of(|m| m.selection),
			Dvui.on_select(|s, m| { ..m, selection: s }),
			Dvui.spans_of(|_| scene.spans),
			Dvui.marks_of(|_| scene.marks),
		]),
		Dvui.button([Dvui.id("dark"), Dvui.on_click(|m| { ..m, dark: Bool.True })], [Dvui.text("Dark")]),
		Dvui.button([Dvui.id("select"), Dvui.on_click(|m| { ..m, selection: { anchor: 8, caret: 16 } })], [Dvui.text("Select")]),
	],
)
