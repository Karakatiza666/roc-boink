app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Routes

# The Android build of the app of this directory (NV9): the files of `android`, then `mobile`, then `Page.boink`.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

at : Str -> TestHost(Model)
at = |url| TestHost.start(view, Routes.start("${url}\n0\n"))

expect {
	t = at("/").html()
	t.contains("mobile home") and t.contains("mobile layout") and !t.contains("ios home") and !t.contains("web home")
}

expect at("/posts/7").html().contains("android post 7")
