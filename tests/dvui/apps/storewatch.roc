app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, column, label, on_click, on_click_with, text, text_of, window]
import core.View
import core.Ctx
import core.Lens
import core.Stored
import core.Codec

# The app of the two-process storage spec (ST9; tests/dvui/real/storewatch-a.txt and
# storewatch-b.txt, tests/dvui/real/run.sh), in the DVUI vocabulary: tests/blitz/real/apps/
# storewatch.roc. `View.persist` keeps `val` in the local key `shared` and reports a removal
# of the key by another process in `note`. "Set A" and "Forget" are this process's own
# writes: they must not fire its own `storage` subscription (a removal that fired would put
# `removed` in `note`).
Model : { val : Str, note : Str }

main = App.{ init!, view }

shared : Stored(Str)
shared = Stored.local("shared", Codec.text)

val_lens : Lens(Model, Str)
val_lens = Lens.new(|m| m.val, |m, f| { ..m, val: f(m.val) })

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { val: "none", note: "" }

problem : Stored.Problem, Model -> Model
problem = |p, m| {
	word =
		match p {
			Removed => "removed"
			Missing => "missing"
			Invalid(_) => "invalid"
			Quota => "quota"
			Unencodable(_) => "unencodable"
			Failed(_) => "failed"
		}
	{ ..m, note: word }
}

set_to : Str, Str -> View(Model)
set_to = |id, v| button([Dvui.id(id), on_click(|m| { ..m, val: v })], [text(id)])

view : View(Model)
view =
	window(
		[Dvui.title("Storage watch")],
		[
			column(
				[],
				[
					View.persist(shared, val_lens, problem),
					label([Dvui.id("val")], [text_of(|m| "val: ${m.val}")]),
					label([Dvui.id("note")], [text_of(|m| "note: ${m.note}")]),
					set_to("set-a", "a1"),
					set_to("set-v2", "v2"),
					set_to("set-v3", "v3"),
					button(
						[
							Dvui.id("forget"),
							on_click_with(
								|m, ctx| {
									ctx.forget!(shared, |_| |m2| m2)
									m
								},
							),
						],
						[text("forget")],
					),
				],
			),
		],
	)
