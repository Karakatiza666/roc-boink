app [Model, main] {
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.Lens
import core.View
import dvui.Dvui

Model : { on : Bool, pair : { left : { n : I64 }, right : { n : I64 } } }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { on: Bool.True, pair: { left: { n: 0 }, right: { n: 0 } } }

pair_lens : Lens(Model, { left : { n : I64 }, right : { n : I64 } })
pair_lens = Lens.new(|m| m.pair, |m, f| { ..m, pair: f(m.pair) })

# The branch builds a focused view (a lift) when the switch calls it, at run time.
view : View(Model)
view =
	Dvui.switch(|m| if m.on "1" else "", |k| if k == "1" Dvui.focus(pair_lens, Dvui.label([], [Dvui.text_of(|p| p.left.n.to_str())])) else Dvui.label([], [Dvui.text("x")]))
