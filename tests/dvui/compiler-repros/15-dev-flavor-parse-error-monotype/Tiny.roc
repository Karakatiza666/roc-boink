import core.View
import core.Attr
import core.Ctx
import core.Template

Model : { n : I64 }

Tiny :: [].{
	Model : Model

	init! : Str, Ctx(Model) => Model
	init! = |_flags, _ctx| { n: 0 }

	view : View(Model)
	view = boink_view

	ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
	ops = boink_template
}

boink_texts : U64, Model, List(U64), U64 -> Str
# The syntax error: a plus with no right operand (boink output for the hole {n +}).
boink_texts = |boink_i, boink_m, _boink_env, _boink_d|
	match boink_i {
		0 => {
			n = boink_m.n
			(n +).to_str()
		}
		_ => ""
	}

boink_t : U64 -> (Model, List(U64), U64 -> Str)
boink_t = |boink_i| |boink_m, boink_env, boink_d| boink_texts(boink_i, boink_m, boink_env, boink_d)

boink_view : View(Model)
boink_view =
	View.el("p", [], [TextOf(boink_t(0))])

boink_labels : Str
boink_labels = "n"

boink_spec_0 : List({ c : U8, n : U32, a : Str, b : Str, i : U64, j : U64 })
boink_spec_0 = [
	{ c: 7, n: 2, a: boink_labels, b: "", i: 0, j: 0 },
	{ c: 1, n: 1, a: "p", b: "", i: 0, j: 0 },
	{ c: 3, n: 0, a: "", b: "1", i: 0, j: 0 },
]

boink_stubs = |{}| { text: Box.box(|_| ""), keys: Box.box(|_| []), act: Box.box(|boink_c| boink_c.model), branch: Box.box(|_| Template.{ ops: [], gates: [] }) }

boink_tb : U64 -> Box((Template.Call(Model) -> Str))
boink_tb = |boink_i| Box.box(|boink_c| boink_texts(boink_i, Box.unbox(boink_c.model), boink_c.env, 0))

boink_op = |boink_o, _boink_cx, boink_st| {
	boink_code = boink_o.c
	match boink_code {
		3 | 5 | 11 | 12 | 13 | 14 => { code: boink_code, n: 0, a: boink_o.a, b: boink_o.b, text: boink_tb(boink_o.i), keys: boink_st.keys, act: boink_st.act, branch: boink_st.branch }
		_ => { code: boink_code, n: boink_o.n, a: boink_o.a, b: boink_o.b, text: boink_st.text, keys: boink_st.keys, act: boink_st.act, branch: boink_st.branch }
	}
}

boink_list : List({ c : U8, n : U32, a : Str, b : Str, i : U64, j : U64 }), (Template.Block -> Ctx(Model)), _ -> List(Template.Op(Model))
boink_list = |boink_spec, boink_cx, boink_st| boink_spec.map(|boink_o| boink_op(boink_o, boink_cx, boink_st))

boink_template : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
boink_template = |boink_cx, _boink_settle!| Template.{ ops: boink_list(boink_spec_0, boink_cx, boink_stubs({})), gates: [] }
