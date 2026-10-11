app [Model, Msg, init, update, render, subscriptions] {
	pf: platform "../../platform/platform/main.roc",
	html: "https://github.com/niclas-ahden/joy-html/releases/download/0.17.0/AcmwFzyfbsf5RALWNdX6cXw1cuuDXt96YfcysNqgFqoG.tar.zst",
	shp: "../../package/main.roc",
}

import pf.Effect
import pf.Sub
import pf.Http
import html.Html exposing [div, input, select, option, text, button]
import html.Attribute exposing [value, on_input, on_change, on_click]
import shp.Cont

# The calculator from the Shpadoinkle tutorial. Each child view only knows its
# own state. `Cont.lift_html` (liftC) connects it to the Model through a lens.
Op : [Add, Sub, Mul]
Model : { op : Op, left : I64, right : I64, fetched : Str }
Msg : Cont.Cont(Model)

num : I64 -> Html(Cont.Cont(I64))
num = |x|
	input([value(x.to_str()), on_input(|s| Cont.set(I64.from_str(s) ?? 0))])

op_select : Html(Cont.Cont(Op))
op_select =
	select(
		[on_change(|s| Cont.pure(|o| match s { "Add" => Add, "Sub" => Sub, "Mul" => Mul, _ => o }))],
		[option([value("Add")], [text("+")]), option([value("Sub")], [text("-")]), option([value("Mul")], [text("*")])],
	)

# An effectful handler: the reply is a continuation, applied to the state at reply time.
fetch_btn : Html(Cont.Cont(Str))
fetch_btn =
	button(
		[on_click(Cont.io(|_| ("loading", [Http.get("answer", |r| Cont.set(match r { Ok(resp) => Str.from_utf8(resp.body) ?? "bad utf8", Err(_) => "error" }))])))],
		[text("fetch")],
	)

apply_op : Op, I64, I64 -> I64
apply_op = |op, l, r|
	match op {
		Add => l + r
		Sub => l - r
		Mul => l * r
	}

init : Str -> (Model, List(Effect.Effect(Msg)))
init = |_flags| ({ op: Add, left: 0, right: 0, fetched: "" }, [])

update : Model, Msg -> (Model, List(Effect.Effect(Msg)))
update = |model, msg| msg.run(model)

render : Model -> Html(Msg)
render = |m|
	div(
		[],
		[
			Cont.lift_html(num(m.left), |l, s| { ..s, left: l }, |s| s.left),
			Cont.lift_html(op_select, |o, s| { ..s, op: o }, |s| s.op),
			Cont.lift_html(num(m.right), |r, s| { ..s, right: r }, |s| s.right),
			text(" = ${apply_op(m.op, m.left, m.right).to_str()}"),
			Cont.lift_html(fetch_btn, |f, s| { ..s, fetched: f }, |s| s.fetched),
			text(m.fetched),
		],
	)

subscriptions : Model -> List(Sub.Sub(Msg))
subscriptions = |_| []
