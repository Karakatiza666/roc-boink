app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Edits

# Compile check of the golden Edits.roc (scripts/boink-test.sh): handler statements that
# edit a list and report it (W5), and the stored mark before the each of `rows`.
Model : Edits.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Edits.init!(flags, ctx)

view : View(Model)
view = Edits.view

# The op list boink emits is the one `Template.lower` makes from the view: codes, counts
# and texts (a handler's `a` with its labels, `=rows` for the edited list). The label
# table, and the stored mark (op 7, `n` 1, `a` "="), are only in boink's list.
shape : Template(Model) -> List(Str)
shape = |t|
	Template.ops_of(t).keep_if(|o| !(o.code == 7 and o.n != 0)).map(|o| "${o.code.to_str()} ${o.n.to_str()} ${o.a}")

marks : Template(Model) -> U64
marks = |t| Template.ops_of(t).keep_if(|o| o.code == 7 and o.n == 1 and o.a == "=").len()

expect {
	cx = |_| Ctx.none({})
	shape(Edits.ops(cx, |_, _| {})) == shape(Template.lower(view, cx)) and marks(Edits.ops(cx, |_, _| {})) == 1
}
