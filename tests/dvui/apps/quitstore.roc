app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Codec
import core.Ctx
import core.Stored
import core.View
import dvui.Dvui

# Stores at the exit (tests/dvui/window/quitstore.sh). The quit handler and the button "Save"
# each start a slow task and then a store. The slow task is longer than the 8 ms that one turn
# of the scheduler gives to tasks, so the store has not begun when that turn ends.
Model : { spun : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { spun: 0 }

quit_key : Stored(Str)
quit_key = Stored.local("quit", Codec.text)

click_key : Stored(Str)
click_key = Stored.local("click", Codec.text)

# A computation with no wait, about 100 ms.
spin : U64, U64 -> U64
spin = |x, left| if (left == 0) x else spin((x * 48271) % 2147483647, left - 1)

slow_store! : Ctx(Model), Stored(Str), U64 => {}
slow_store! = |ctx, key, seed| {
	ctx.run!(
		|io| {
			n = spin(seed, 30_000_000)
			io.write!(|m| { ..m, spun: n })
			Ok({})
		},
	)
	ctx.store!(key, "kept", |_| |m| m)
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Quit store")],
		[
			Sub(
				"window",
				"quit",
				On(
					"quit",
					0,
					With(
						|m, _, _, _, ctx| {
							slow_store!(ctx, quit_key, m.spun + 1)
							m
						},
					),
				),
			),
			Dvui.button(
				[
					Dvui.id("save"),
					Dvui.on_click_with(
						|m, ctx| {
							slow_store!(ctx, click_key, m.spun + 1)
							m
						},
					),
				],
				[Dvui.text("Save")],
			),
			Dvui.label([Dvui.id("spun")], [Dvui.text_of(|m| "spun ${m.spun.to_str()}")]),
		],
	)
