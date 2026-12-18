app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, focus, on, on_click_run, on_input, prop_of, text, text_of]
import core.View
import core.Lens
import core.Ctx
import core.Http

# The calculator of the Shpadoinkle tutorial. Each part view only
# knows its own state. `focus` (liftC) connects it to the Model through a
# lens, one time, when the view is built.
Op : [Add, Sub, Mul]

Model : { op : Op, left : I64, right : I64, fetched : Str }

num : View(I64)
num = el("input", [prop_of("value", |x| x.to_str()), on_input(|s, _| I64.from_str(s) ?? 0)], [])

op_select : View(Op)
op_select =
	el(
		"select",
		[
			on(
				"change",
				|s, o| match s {
					"Add" => Add
					"Sub" => Sub
					"Mul" => Mul
					_ => o
				},
			),
		],
		[el("option", [attr("value", "Add")], [text("+")]), el("option", [attr("value", "Sub")], [text("-")]), el("option", [attr("value", "Mul")], [text("*")])],
	)

# A task started by the click: the reply is applied to the state at reply time.
fetch_btn : View(Str)
fetch_btn =
	el(
		"button",
		[on_click_run(|_| "loading", Http.get("answer").task(Http.as_text, |r| |_| r ?? "error"))],
		[text("fetch")],
	)

apply_op : Op, I64, I64 -> I64
apply_op = |op, l, r|
	match op {
		Add => l + r
		Sub => l - r
		Mul => l * r
	}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { op: Add, left: 0, right: 0, fetched: "" }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			focus(Lens.new(|s| s.left, |s, f| { ..s, left: f(s.left) }), num),
			focus(Lens.new(|s| s.op, |s, f| { ..s, op: f(s.op) }), op_select),
			focus(Lens.new(|s| s.right, |s, f| { ..s, right: f(s.right) }), num),
			text_of(|m| " = ${apply_op(m.op, m.left, m.right).to_str()}"),
			focus(Lens.new(|s| s.fetched, |s, f| { ..s, fetched: f(s.fetched) }), fetch_btn),
			text_of(|m| m.fetched),
		],
	)
