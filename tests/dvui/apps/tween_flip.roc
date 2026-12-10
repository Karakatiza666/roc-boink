app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Tween
import core.View
import core.Ctx
import core.Lens

# E8e (tests/dvui/scripts/tween_flip.scm): FLIP on DVUI. Two keyed items 20 px high with
# `Dvui.animate_items(Tween.flip(..))`, a button that reverses them, and one that drops
# the first item (it leaves with an outro and stays in the flow, R5).
Item : { id : Str }

Model : { items : List(Item) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { items: [{ id: "a" }, { id: "b" }] }

view : View(Model)
view =
	Dvui.window(
		[],
		[
			Dvui.column(
				[Dvui.id("main")],
				[
					Dvui.row(
						[],
						[
							button("reverse", |m| { items: m.items.rev() }),
							button("drop", |m| { items: m.items.drop_first(1) }),
						],
					),
					Dvui.column([Dvui.id("items"), Dvui.gap(0), Dvui.pad(0)], [Dvui.each(items_lens, |i| i.id, item)]),
				],
			),
		],
	)

button : Str, (Model -> Model) -> View(Model)
button = |name, f| Dvui.button([Dvui.id(name), Dvui.on_click(f)], [Dvui.text(name)])

item : View(Item)
item =
	Dvui.column(
		[
			Dvui.class_of(|i| i.id),
			Dvui.height(Px(20)),
			Dvui.animate_items(Tween.flip({ duration: 200, easing: Linear })),
			Dvui.outro(Tween.fade({ duration: 200 })),
		],
		[Dvui.text_of(|i| i.id)],
	)

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })
