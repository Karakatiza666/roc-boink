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

# Sheets and covers on the native stack: a page opens as a sheet or a cover when its
# `<script module>` has `screen : Mobile.Screen`. `compose` is a half sheet with a leave guard on
# its draft, `photo` a full sheet, `about` a cover; a post is a push, also inside a sheet. Back, a
# drag down, a tap on the scrim and the close button of the bar close a sheet. See GUIDE "Sheets
# and covers".
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(if (flags == "") "/" else flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
