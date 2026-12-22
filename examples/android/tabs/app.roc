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

# Tabs on the native stack: the root layout's `tabs` (routes/Layout.boink) gives the app a tab bar,
# and each tab has its own stack. A tab keeps its pages and their state while another tab shows. A
# push of a page that another tab owns (`/profile/edit` from the home) selects that tab. Back at
# the root of a tab that is not the first selects the first tab. See GUIDE "Tabs".
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(if (flags == "") "/" else flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
