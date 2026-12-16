app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import TodoMvc

# The mutant of the sets test (scripts/blitz.sh sets): the Blitz TodoMVC
# (examples/blitz/todomvc_tpl/app.roc) whose op list states wrong read sets. Every
# hole, show flag and switch key claims to read only field 0 of the model (`todos`), so
# typing in the new todo field (it writes `draft`) or a filter click (`filter`) skips
# holes that changed. The debug check (--boink-check) must report a broken read set.
# scripts/blitz.sh builds it next to a copy of examples/blitz/todomvc_tpl/TodoMvc.boink.
Model : TodoMvc.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| TodoMvc.init!(flags, ctx)

view : View(Model)
view = TodoMvc.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |cx, settle!| wrong(TodoMvc.ops(cx, settle!))

wrong : Template(Model) -> Template(Model)
wrong = |t| Template.{ ops: Template.ops_of(t).map(wrong_op), gates: Template.gates_of(t) }

# Codes 3 (text hole), 5 (show), 6 (switch, and its branches), 11 to 14 (attribute,
# property, boolean and style holes): `b` "1" is the set { field 0 }.
wrong_op : Template.Op(Model) -> Template.Op(Model)
wrong_op = |o|
	if o.code == 3 or o.code == 5 or (o.code >= 11 and o.code <= 14) {
		{ ..o, b: "1" }
	} else if o.code == 6 {
		br = Box.unbox(o.branch)
		{ ..o, b: "1", branch: Box.box(|k| wrong(br(k))) }
	} else {
		o
	}
