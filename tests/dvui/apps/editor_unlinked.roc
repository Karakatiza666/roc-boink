app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import dvui.Dvui

# A code editor in an app whose `main` has no `editor: {}`, which roc alone cannot refuse. The
# place of the editor shows the line to add (tests/dvui/scripts/editor_unlinked.scm).
Model : { open : Bool, text : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.False, text: "a" }

view : View(Model)
view = Dvui.window(
	[Dvui.title("Editor")],
	[
		Dvui.button([Dvui.id("open"), Dvui.on_click(|m| { ..m, open: Bool.True })], [Dvui.text("Open")]),
		Dvui.show(|m| m.open, Dvui.code_editor([Dvui.id("src"), Dvui.code_of(|m| m.text)])),
	],
)
