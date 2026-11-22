app [Model, init!, view, keep] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import html.Html exposing [attr, el, text_of]
import core.View
import core.Ctx

# Dev mode level 3 (docs/DEV-MODEL-KEEP.md 6, 8.1; tests/desktop/dev/keep-init-*.txt):
# `init!` runs on a kept reload as on a fresh start, then `keep.load` puts the saved model
# in, and the writes of the tasks `init!` started reach the kept model. Each start counts
# itself in `boots` from a task; the button counts clicks. After a kept reload `boots` is
# the saved count plus one and `count` is the saved one.
Model : { count : U64, boots : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, ctx| {
	ctx.run!(
		|io| {
			io.write!(|m| { ..m, boots: m.boots + 1 })
			Ok({})
		},
	)
	{ count: 0, boots: 0 }
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "inc"), Html.on_click(|m| { ..m, count: m.count + 1 })], [text_of(|m| "count ${m.count.to_str()}")]),
			el("span", [attr("id", "boots")], [text_of(|m| "boots ${m.boots.to_str()}")]),
		],
	)

keep : { save : Model -> Try(Str, Str), load : Str, Model -> Try(Model, Str) }
keep = { save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }
