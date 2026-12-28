app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.Lazy
import core.View
import dvui.Dvui

# The range handler of a lazy list that is empty (script lazy_empty.txt, `zig build
# dvui-test-walk -Ddvui`): a list alone in its scroll, one beside its empty-state label, and
# one that is empty from the start. `len` is 9 until the handler runs.
Model : { alone : List(U64), labelled : List(U64), never : List(U64), a : U64, b : U64, c : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	rows = (0.U64..<100).iter().collect()
	{ alone: rows, labelled: rows, never: [], a: 9, b: 9, c: 9 }
}

rows_of : ((Model -> List(U64)), (Model, List(U64) -> Model)), (Model, U64 -> Model) -> View(Model)
rows_of = |(get, set), heard|
	Dvui.each_lazy(
		{ get, over: |m, f| set(m, f(get(m))) },
		|n| n.to_str(),
		Lazy.{ on_range: |r, m| heard(m, r.len) },
		Dvui.label([], [Dvui.text_of(|n| n.to_str())]),
	)

len_label : Str, (Model -> U64) -> View(Model)
len_label = |id, len| Dvui.label([Dvui.id(id)], [Dvui.text_of(|m| len(m).to_str())])

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("lazy empty")],
		[
			Dvui.column(
				[],
				[
					Dvui.button([Dvui.id("clear"), Dvui.on_click(|m| { ..m, alone: [], labelled: [] })], [Dvui.text("clear")]),
					len_label("a", |m| m.a),
					len_label("b", |m| m.b),
					len_label("c", |m| m.c),
					Dvui.scroll(Vertical, [Dvui.min_height(60), Dvui.max_height(60)], [rows_of((|m| m.alone, |m, x| { ..m, alone: x }), |m, n| { ..m, a: n })]),
					Dvui.scroll(
						Vertical,
						[Dvui.min_height(60), Dvui.max_height(60)],
						[
							rows_of((|m| m.labelled, |m, x| { ..m, labelled: x }), |m, n| { ..m, b: n }),
							Dvui.show(|m| m.labelled.is_empty(), Dvui.label([], [Dvui.text("none")])),
						],
					),
					Dvui.scroll(Vertical, [Dvui.min_height(60), Dvui.max_height(60)], [rows_of((|m| m.never, |m, x| { ..m, never: x }), |m, n| { ..m, c: n })]),
				],
			),
		],
	)
