app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import macos.Mac

# MP1: an item action outside its list (BOINK_CONSOLIDATE MP1). The `RemoveIf` on the button
# is in no `each`, so the checked lowering gives it op 15 and the engine reports it once with
# the check on (tests/macos/misplaced.out). The button's own click handler still works: the
# action does nothing, and nothing else changes.
Model : { n : I64 }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0 }

view : View(Model)
view =
	Mac.vstack(
		[],
		[
			Mac.text([], [View.text_of(|m| m.n.to_str())]),
			Mac.button(
				[Mac.on_click(|m| { n: m.n + 1 }), Mac.Prop.one(RemoveIf("click", |m, _, _, _| m.n > 5))],
				[View.text("go")],
			),
		],
	)

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
