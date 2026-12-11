app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	url: "https://github.com/niclas-ahden/roc-url/releases/download/0.7.0/DCKNTirZCLugy1ZydPLrYpefR71RYq1HFUpgQVSNvaFy.tar.zst",
}

import core.App
import html.Html exposing [attr, el, on_click_with, on_url_change, on_with, text, text_of]
import core.View
import core.Ctx
import url.Uri

# The Joy navigation test app (niclas-ahden/joy) on the
# block host: `replace_url!` as you type, `push_url!`, `navigate!` (a full
# page load), and `on_url_change` for Back and Forward. `init!` reads the
# query from `current_url!`.
Model : Str

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.current_url!(|u| |_| query_of(u))
	""
}

## The "q" parameter of a URL, percent-decoded.
query_of : Str -> Str
query_of = |u|
	match u.split_first("?") {
		Ok({ before: _, after }) => {
			search = match after.split_first("#") {
				Ok(p) => p.before
				Err(_) => after
			}
			params = Uri.query_params(Uri.parse("?${search}"))
			match params.find_first(|(k, _v)| k == "q") {
				Ok((_k, v)) => v
				Err(_) => ""
			}
		}
		Err(_) => ""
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
						|q, _, ctx| {
							ctx.replace_url!("?q=${Uri.percent_encode(q)}")
							q
						},
					),
				],
				[],
			),
			el("p", [attr("id", "query")], [text_of(|m| "Current query: ${m}")]),
			el(
				"button",
				[
					attr("id", "push"),
					on_click_with(
						|m, ctx| {
							ctx.push_url!("?demo=push")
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
							ctx.navigate!("?reloaded=1")
							m
						},
					),
				],
				[text("Reload with ?reloaded=1")],
			),
			on_url_change(|u, _| query_of(u)),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
