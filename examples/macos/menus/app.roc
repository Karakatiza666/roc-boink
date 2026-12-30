app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Notes

# The menu elements (site/content/macos/menus.md): items in the File menu and a menu of the
# app's own, a context menu on each row and a menu button. `boink build` compiles Notes.boink
# to Notes.roc in a staged copy (.boink/), then builds the app.
Model : Notes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Notes.init!(args, ctx)

view : View(Model)
view = Notes.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Notes.ops
