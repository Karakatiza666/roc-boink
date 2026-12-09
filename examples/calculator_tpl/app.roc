app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [el, text, text_of, prop_of, attr, on, on_input, on_click_with, focus]
import core.View
import core.Lens
import core.Ctx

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
		[on("change", |s, o| match s { "Add" => Add, "Sub" => Sub, "Mul" => Mul, _ => o })],
		[el("option", [attr("value", "Add")], [text("+")]), el("option", [attr("value", "Sub")], [text("-")]), el("option", [attr("value", "Mul")], [text("*")])],
	)

# An effectful handler: the reply is applied to the state at reply time.
fetch_btn : View(Str)
fetch_btn =
	el(
		"button",
		[
			on_click_with(
				|_, ctx| {
					ctx.get!(
						"answer",
						|r| |_|
							match r {
								Ok(resp) => Str.from_utf8_lossy(resp.body)
								Err(_) => "error"
							},
					)
					"loading"
				},
			),
		],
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
