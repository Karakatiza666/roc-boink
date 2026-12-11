app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, on_with, text, text_of]
import core.View
import core.Ctx

# The Joy debounce example (niclas-ahden/joy) on the block host.
# Each key press starts the "search" timer again, so the search runs one
# time, 200 ms after the typing stops, with the last text. Cancel drops the timer.
Model : { typed : Str, searched : Str, searches : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { typed: "", searched: "", searches: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el(
				"input",
				[
					attr("id", "search"),
					attr("placeholder", "Search..."),
					on_with(
						"input",
						|s, m, ctx| {
							ctx.debounce!("search", 200, |m2| { ..m2, searched: m2.typed, searches: m2.searches + 1 })
							{ ..m, typed: s }
						},
					),
				],
				[],
			),
			el(
				"button",
				[
					attr("id", "cancel"),
					on_click_with(
						|m, ctx| {
							ctx.cancel!("search")
							m
						},
					),
				],
				[text("Cancel")],
			),
			el("p", [attr("id", "searched")], [text_of(|m| "searched for: ${m.searched}")]),
			el("p", [attr("id", "searches")], [text_of(|m| "searches: ${m.searches.to_str()}")]),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
