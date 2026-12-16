app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.Ctx
import core.View
import core.Lens
import core.Stored
import core.Codec
import html.Html exposing [attr, el, on_click, on_click_with, text, text_of]

# The app of the two-process storage spec (ST9; tests/blitz/real/storewatch-a.txt and
# storewatch-b.txt, tests/blitz/real/run.sh): `View.persist` keeps `val` in the local key
# `shared` and reports a removal of the key by another process in `note`. Two processes of
# this app share `<data dir>/boink-storage.json`: the buttons of one change the file, the
# other takes the change through the `storage` subscription. "Set A" and "Forget" are this
# process's own writes: they must not fire its own subscription (a removal that fired would
# put `removed` in `note`).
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
set_to = |id, v| el("button", [attr("id", id), on_click(|m| { ..m, val: v })], [text(id)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			View.persist(shared, val_lens, problem),
			el("p", [attr("id", "val")], [text_of(|m| "val: ${m.val}")]),
			el("p", [attr("id", "note")], [text_of(|m| "note: ${m.note}")]),
			set_to("set-a", "a1"),
			set_to("set-v2", "v2"),
			set_to("set-v3", "v3"),
			el(
				"button",
				[
					attr("id", "forget"),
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
	)
