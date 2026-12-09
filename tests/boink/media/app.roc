app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Media

# Compile check of the golden Media.roc (`<boink:media>`, docs/COLOR_SCHEME_DESIGN.md M3), and
# expects on the test host (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Media.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Media.init!(flags, ctx)

view : View(Model)
view = Media.view

start : Model
start = { scheme: "light", motion: "no-preference" }

# The handler's parameter is the keyword the host sends.
expect {
	h = TestHost.start(view, start).fire_on("media", 0, "media", "dark").fire_on("media", 1, "media", "reduce")
	m = h.model()
	m.scheme == "dark" and m.motion == "reduce" and h.lawful() and h.html().contains("<p>dark reduce</p>")
}

# The L3 form of the same two subscriptions (packages/html/Html.roc).
l3 : View(Model)
l3 = View.el(
	"main",
	[],
	[
		Html.on_scheme(|s, m| { ..m, scheme: if s == Dark "dark" else "light" }),
		Html.on_reduced_motion(|r, m| { ..m, motion: if r "reduce" else "no-preference" }),
	],
)

# The subscription ops: code, mode, kind and argument. boink adds its write set above the
# mode bits (E2).
subs : Template(Model) -> List((U8, U32, Str, Str))
subs = |t| Template.ops_of(t).keep_if(|o| o.code == 8).map(|o| (o.code, o.n.bitwise_and(7), o.a, o.b))

# boink lowers `<boink:media>` to the Sub of `Html.on_scheme` and `Html.on_reduced_motion`.
expect {
	cx = |_| Ctx.none({})
	got = subs(Template.lower(view, cx))
	got == subs(Template.lower(l3, cx)) and got == [(8, 0, "media", "prefers-color-scheme\ndark\nlight"), (8, 0, "media", "prefers-reduced-motion\nreduce\nno-preference")]
}

# The op list boink emits (`Media.ops`) is the one `Template.lower` makes from the view.
expect {
	cx = |_| Ctx.none({})
	subs(Media.ops(cx, |_, _| {})) == subs(Template.lower(view, cx))
}
