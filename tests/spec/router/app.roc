app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, on_port, text, text_of]
import core.View
import core.Ctx
import core.Router

# The app of tests/spec/specs/router.scm (RT4): the web router host, `platforms/web/www/router.js`.
# It starts under the base `/router` (the router drops the trailing slash of the page's URL),
# sends a command in `init!` (it waits for the add-on), shows where the router says the app is,
# and has a link, a link with a trailing slash, a button for a `javascript:` URL, a button for a
# push, a tall page (`#deep` is near its end) for the scroll rules, a scroll box (`#box`, with the
# marker `#mark` at its end) for the element scroll, same-page fragment links (`#jump` to `#frag` in the middle of the page, `#nomatch` to no element), a button that turns view transitions on (`#tr`), and a button that switches to Hash URLs with
# two links to try them (`#h1`, `#intro`).
Model : { nav : Router.Nav }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	Router.start!(ctx, { base: "/router", transitions: Bool.False, urls: Path })
	Router.replace!(ctx, "/router/?early=1")
	{ nav: Router.start("/router/", 0) }
}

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
		[attr("id", "page"), attr("style", "position:absolute;top:0;left:0;height:3000px")],
		[
			el("p", [attr("id", "where")], [text_of(|m| "${m.nav.url} at ${m.nav.at.to_str()}")]),
			el("a", [attr("id", "about"), attr("href", "/router/about")], [text("About")]),
			el("a", [attr("id", "slash"), attr("href", "/router/slash/")], [text("Slash")]),
			el("a", [attr("id", "jump"), attr("href", "#frag")], [text("Jump")]),
			el("a", [attr("id", "nomatch"), attr("href", "#nothing")], [text("No target")]),
			el("i", [attr("id", "frag"), attr("style", "position:absolute;top:1500px;left:0")], [text("Fragment target")]),
			el(
				"button",
				[
					attr("id", "tr"),
					on_click_with(
						|m, ctx| {
							Router.start!(ctx, { base: "/router", transitions: Bool.True, urls: Path })
							m
						},
					),
				],
				[text("Transitions")],
			),
			el(
				"button",
				[
					attr("id", "push-x"),
					on_click_with(
						|m, ctx| {
							Router.push!(ctx, "/router/x?n=1")
							m
						},
					),
				],
				[text("Push x")],
			),
			el(
				"button",
				[
					attr("id", "push-js"),
					on_click_with(
						|m, ctx| {
							Router.push!(ctx, "javascript:document.title='pwned'")
							m
						},
					),
				],
				[text("Push javascript")],
			),
			el(
				"button",
				[
					attr("id", "hash"),
					on_click_with(
						|m, ctx| {
							Router.start!(ctx, { base: "", transitions: Bool.False, urls: Hash })
							m
						},
					),
				],
				[text("Hash URLs")],
			),
			el(
				"button",
				[
					attr("id", "reset"),
					on_click_with(
						|m, ctx| {
							Router.reset!(ctx, ["/first", "/last"])
							m
						},
					),
				],
				[text("Reset")],
			),
			el("a", [attr("id", "h1"), attr("href", "#/h1")], [text("Hash route")]),
			el("a", [attr("id", "intro"), attr("href", "#intro")], [text("Fragment")]),
			el(
				"div",
				[attr("id", "box"), attr("data-boink-scroll", "box"), attr("tabindex", "0"), attr("style", "position:absolute;top:100px;left:0;width:200px;height:100px;overflow:auto")],
				[el("div", [attr("style", "position:relative;height:1000px")], [el("i", [attr("id", "mark"), attr("style", "position:absolute;top:900px;left:0;width:20px;height:20px")], [])])],
			),
			el("a", [attr("id", "deep"), attr("href", "/router/deep"), attr("style", "position:absolute;top:2800px")], [text("Deep")]),
			on_port("boink.nav", arrived),
		],
	)
