app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.Ctx
import core.View

# The `Ctx` calls with nothing to act on in a Blitz app (NV1): each does nothing and is one
# line in the host's log at its first call, whatever calls it (`init!`, two handlers, two
# ports).
Model : { n : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, ctx| {
	ctx.push_url!("/start")
	{ n: 0 }
}

calls : Str, (Ctx(Model) => {}) -> View(Model)
calls = |id, call!|
	el(
		"button",
		[
			attr("id", id),
			Html.on_click_with(
				|m, ctx| {
					call!(ctx)
					{ n: m.n + 1 }
				},
			),
		],
		[text(id)],
	)

view : View(Model)
view =
	el(
		"main",
		[],
		[
			calls("navigate", |ctx| ctx.navigate!("https://a.example/")),
			calls("navigate-again", |ctx| ctx.navigate!("/c")),
			calls("push", |ctx| ctx.push_url!("/a")),
			calls("replace", |ctx| ctx.replace_url!("/b")),
			calls("port", |ctx| ctx.port_send!("level", "1")),
			calls("other-port", |ctx| ctx.port_send!("volume", "2")),
			el("p", [attr("id", "n")], [text_of(|m| m.n.to_str())]),
		],
	)
