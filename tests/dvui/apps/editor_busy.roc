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

# A code editor of an app that changes the text at each edit (it adds a `.` at the start), and
# that does not take an edit with a `#` (tests/dvui/scripts/editor_busy.scm).
Model : { text : Str, selection : Editor.Selection }

main = App.{ init!, view, editor: {} }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "é😀 two", selection: { anchor: 0, caret: 0 } }

edited : Editor.Edit, Model -> Model
edited = |edit, m| if (edit.added.contains("#")) m else { ..m, text: ".${Editor.apply(m.text, edit)}" }

select : U64, U64 -> (Model -> Model)
select = |anchor, caret| |m| { ..m, selection: { anchor, caret } }

view : View(Model)
view = Dvui.window(
	[Dvui.title("Editor")],
	[
		Dvui.code_editor([
			Dvui.id("src"),
			Dvui.height(Px(100)),
			Dvui.code_of(|m| m.text),
			Dvui.on_edit(edited),
			Dvui.selection_of(|m| m.selection),
			Dvui.on_select(|selection, m| { ..m, selection }),
		]),
		Dvui.label([Dvui.id("text")], [Dvui.text_of(|m| m.text)]),
		Dvui.button([Dvui.id("inside"), Dvui.on_click(select(1, 4))], [Dvui.text("Inside of characters")]),
		Dvui.button([Dvui.id("past"), Dvui.on_click(select(1000, 1000))], [Dvui.text("Past the end")]),
	],
)
