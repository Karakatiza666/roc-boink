app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	shp: "../../package/core.roc",
}

import shp.Html exposing [el, text, text_of, attr, on_with, on_click_with]
import shp.Ctx

# The Joy debounce example (platform/examples/debounce.roc) on the block host.
# Each key press starts the "search" timer again, so the search runs one
# time, 200 ms after the typing stops, with the last text. Cancel drops the timer.
Model : { typed : Str, searched : Str, searches : U64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { typed: "", searched: "", searches: 0 }

view : Html(Model)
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
