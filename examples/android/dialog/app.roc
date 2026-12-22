app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Routes

# Dialogs on the native stack: a `<dialog>` shows as an alert while it is mounted. Home asks a
# question at the root, `edit` asks one on a pushed page and a second one when its leave guard
# holds a Back, `share` (a half sheet) asks one with no button. Back closes the dialog first, never
# the page or the sheet under it. See GUIDE "Dialogs".
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(if (flags == "") "/" else flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
