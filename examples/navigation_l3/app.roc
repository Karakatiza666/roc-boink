app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, on_port, on_with, text, text_of]
import core.View
import core.Ctx
import core.Codec
import core.Router

# The navigation test app (niclas-ahden/joy) with the programmatic `Router`, no `routes/`: the
# model keeps where the app is (`Router.Nav`), the host answers every navigation on the port
# `boink.nav` (Back and Forward too), and the app writes its model in that one place.
# `Router.replace!` as you type, `Router.push!`, and `Router.load!` (a full page load). The
# query is typed: `Router.search` reads it as a record, `Router.with_search` writes it.
# `init!` reads the URL the page starts with from `current_url!`. Two links: one inside the app
# (the web's router.js and the Blitz host take its click as a push) and one to another site.
Model : { nav : Router.Nav }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.current_url!(|u| |_| { nav: Router.start(u, 0) })
	{ nav: Router.start("", 0) }
}

Search : { q : Try(Str, [Missing]) }

## The "q" parameter of the URL the app is at, percent-decoded ("" when there is none).
query_of : Model -> Str
query_of = |m| {
	found : Try(Search, [Invalid(Str)])
	found = Router.search(m.nav, Codec.form({}))
	match found {
		Ok({ q: Ok(q) }) => q
		_ => ""
	}
}

## The address of this page with the query `?q=...` (the form of a `Search`).
with_q : Model, Str -> Str
with_q = |m, q| {
	search : Search
	search = { q: Ok(q) }
	Router.with_search(Router.path(m.nav.url), Codec.form({}), search) ?? Router.path(m.nav.url)
}

## What the host reports: the model follows the URL.
arrived : Str, Model -> Model
arrived = |event, m|
	match Router.event(event) {
		Ok(Nav(e)) => { nav: Router.apply(m.nav, e) }
		_ => m
	}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("h1", [], [text("Navigation")]),
			el(
				"input",
				[
					attr("id", "search"),
					attr("placeholder", "Search..."),
					on_with(
						"input",
						|q, m, ctx| {
							Router.replace!(ctx, with_q(m, q))
							m
						},
					),
				],
				[],
			),
			el("p", [attr("id", "query")], [text_of(|m| "Current query: ${query_of(m)}")]),
			el(
				"button",
				[
					attr("id", "push"),
					on_click_with(
						|m, ctx| {
							Router.push!(ctx, "${Router.path(m.nav.url)}?demo=push")
							m
						},
					),
				],
				[text("Push ?demo=push")],
			),
			el(
				"button",
				[
					attr("id", "reload"),
					on_click_with(
						|m, ctx| {
							Router.load!(ctx, "${Router.path(m.nav.url)}?reloaded=1")
							m
						},
					),
				],
				[text("Reload with ?reloaded=1")],
			),
			el("a", [attr("id", "about"), attr("href", "/navigation_l3/about")], [text("About")]),
			el("a", [attr("id", "docs"), attr("href", "https://example.com/docs")], [text("Docs")]),
			on_port("boink.nav", arrived),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
