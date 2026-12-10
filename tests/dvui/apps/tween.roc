app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Prop
import dvui.Tween
import core.View
import core.Ctx
import core.Lens

# E8c (tests/dvui/scripts/tween.scm, tween-walk.scm): the DVUI host plays `dvui.Tween` specs.
# One part per kind (fade both ways, fly, slide and custom in), a fade that plays under
# reduced motion (`always`), a global intro inside a part, a spec with no frames (a check
# line), and a keyed list of 100 items for the walk-time bench.
Item : { id : Str }

Model : { fade : Bool, fly : Bool, slide : Bool, custom : Bool, always : Bool, outer : Bool, bad : Bool, items : List(Item) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	fade: Bool.False,
	fly: Bool.False,
	slide: Bool.False,
	custom: Bool.False,
	always: Bool.False,
	outer: Bool.False,
	bad: Bool.False,
	items: [],
}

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
							button("fade_btn", |m| { ..m, fade: !m.fade }),
							button("fly_btn", |m| { ..m, fly: !m.fly }),
							button("slide_btn", |m| { ..m, slide: !m.slide }),
							button("custom_btn", |m| { ..m, custom: !m.custom }),
							button("always_btn", |m| { ..m, always: !m.always }),
							button("outer_btn", |m| { ..m, outer: !m.outer }),
							button("bad_btn", |m| { ..m, bad: !m.bad }),
							button("fill", fill),
							button("clear", |m| { ..m, items: [] }),
						],
					),
					Dvui.show(|m| m.fade, Dvui.label([Dvui.id("box"), Dvui.in_out(Tween.fade({ duration: 200 }))], [Dvui.text("fade")])),
					Dvui.show(|m| m.fly, Dvui.label([Dvui.id("fly"), Dvui.intro(Tween.fly({ y: 20, duration: 200 }))], [Dvui.text("fly")])),
					Dvui.show(|m| m.slide, Dvui.column([Dvui.id("slide"), Dvui.intro(Tween.slide({ duration: 200, easing: Linear }))], [Dvui.text("slide")])),
					Dvui.show(|m| m.custom, Dvui.label([Dvui.id("custom"), Dvui.intro(Tween.custom({ duration: 200, easing: Linear, frame: |_t, u| { dx: u * 8 } }))], [Dvui.text("custom")])),
					Dvui.show(|m| m.always, Dvui.label([Dvui.id("always"), Dvui.in_out(Tween.fade({ duration: 200 }).always())], [Dvui.text("always")])),
					# The inner part mounts with the outer one: only a global intro plays then.
					Dvui.show(|m| m.outer, Dvui.column([Dvui.id("outer")], [Dvui.show(|_m| Bool.True, Dvui.label([Dvui.id("inner"), Dvui.intro(Tween.fade({ duration: 200 }).global())], [Dvui.text("inner")]))])),
					Dvui.show(|m| m.bad, Dvui.label([Dvui.id("bad"), Prop.static("data-boink-in", "tween duration=200")], [Dvui.text("bad")])),
					Dvui.column([Dvui.id("items")], [Dvui.each(items_lens, |i| i.id, item)]),
				],
			),
		],
	)

button : Str, (Model -> Model) -> View(Model)
button = |name, f| Dvui.button([Dvui.id(name), Dvui.on_click(f)], [Dvui.text(name)])

fill : Model -> Model
fill = |m| {
	var $items = []
	for k in 0.U64..<100 {
		$items = $items.append({ id: "i${k.to_str()}" })
	}
	{ ..m, items: $items }
}

item : View(Item)
item = Dvui.label([Dvui.class("item"), Dvui.intro(Tween.fade({ duration: 60000 }))], [Dvui.text_of(|i| i.id)])

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })
