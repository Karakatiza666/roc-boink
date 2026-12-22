app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Labels

# DL: Labels.roc is boink's module of Labels.boink for the DVUI target (run.sh), with
# label scopes and handler labels in its view.
Model : Labels.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	todos: [{ id: "a", title: "milk", done: Bool.False }, { id: "b", title: "eggs", done: Bool.False }],
	draft: "",
	dark: Bool.False,
	open: Bool.True,
	tab: 0,
	k: "k",
	rows: [{ id: "r1", name: "one" }, { id: "r2", name: "two" }],
	sel: "r1",
	ticks: 0,
}

view : View(Model)
view = Labels.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Labels.ops
