app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, show, text, text_of]
import core.View
import core.Ctx

# The user's colour scheme and reduced motion preference in Roc (docs/COLOR_SCHEME_DESIGN.md).
# `Html.on_scheme` and `Html.on_reduced_motion` give one turn when their node mounts, then one
# turn for each change. The page colours come from CSS; Roc shows the values as text.
# The Blitz copy of examples/scheme_l3/app.roc (only the platform line differs). It is also the
# app of the theme check (tests/blitz/theme); the media parity specs
# (tests/parity/specs/media_*.scm) run examples/scheme_l3/app.roc on both spec runners:
# `#log` lists each turn; `#hide` removes the two subscriptions; `#renew` replaces them
# with new ones in one update.
Model : { scheme : [Light, Dark], reduce : Bool, log : List(Str), shown : Bool, gen : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { scheme: Light, reduce: Bool.False, log: [], shown: Bool.True, gen: 0 }

css : Str
css =
	\\body { background: rgb(255, 255, 255); color: rgb(0, 0, 0); }
	\\@media (prefers-color-scheme: dark) { body { background: rgb(0, 0, 0); color: rgb(255, 255, 255); } }

subs : U64 -> View(Model)
subs = |_|
	el(
		"span",
		[],
		[
			Html.on_scheme(|scheme, m| { ..m, scheme, log: m.log.append(if (scheme == Dark) "scheme dark" else "scheme light") }),
			Html.on_reduced_motion(|reduce, m| { ..m, reduce, log: m.log.append(if (reduce) "motion reduce" else "motion no-preference") }),
		],
	)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("p", [attr("id", "scheme")], [text_of(|m| if (m.scheme == Dark) "dark" else "light")]),
			el("p", [attr("id", "motion")], [text_of(|m| if (m.reduce) "reduce" else "no-preference")]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ", "))]),
			el("button", [attr("id", "hide"), on_click(|m| { ..m, shown: !m.shown })], [text_of(|m| if (m.shown) "hide" else "show")]),
			el("button", [attr("id", "renew"), on_click(|m| { ..m, gen: m.gen + 1 })], [text("renew")]),
			show(|m| m.shown, View.switch_on(|m| m.gen % 2, [0, 1], subs)),
		],
	)
