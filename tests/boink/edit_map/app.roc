app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Maps

# Compile check of the golden Maps.roc (scripts/boink-test.sh): reporting maps and filters
# (PF3), `boink_same_rows` and `boink_same_items`, and the field tables on the stored marks.
Model : Maps.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Maps.init!(flags, ctx)

view : View(Model)
view = Maps.view

# The op list boink emits is the one `Template.lower` makes from the view: codes, counts
# and texts (a handler's `a` with its labels, `=rows` for the edited list). The label
# table, and the stored marks (op 7, `n` 1, `a` "=" and the field table of a mapped list), are
# only in boink's list.
shape : Template(Model) -> List(Str)
shape = |t|
	Template.ops_of(t).keep_if(|o| !(o.code == 7 and o.n != 0)).map(|o| "${o.code.to_str()} ${o.n.to_str()} ${o.a}")

marks : Template(Model) -> List(Str)
marks = |t| Template.ops_of(t).keep_if(|o| o.code == 7 and o.n == 1 and o.a.starts_with("=")).map(|o| o.a)

expect {
	cx = |_| Ctx.none({})
	shape(Maps.ops(cx, |_, _| {})) == shape(Template.lower(view, cx)) and marks(Maps.ops(cx, |_, _| {})) == ["= rows.id rows[].done rows[].label rows[].score rows[].pos.x rows[].kind rows[].tags rows[].q", "= items.id items", "=", "="]
}
