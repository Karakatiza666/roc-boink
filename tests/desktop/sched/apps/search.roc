app [Model, init!, view] {
	pf: platform "../../../../platforms/desktop/main.roc",
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
}

import core.Io
import core.Ctx
import core.Lens
import core.Remote
import core.View
import html.Html exposing [attr, el, text, text_of]
import pf.Args

# Milestone M1: examples/dvui/search.roc with an html view (tests/desktop/sched/search.txt).
# The task logic is the DVUI example's, unchanged. View: text_input -> input, lines ->
# label (the lines joined by "\n"), column -> div, window -> main.
SearchErr : [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8]

Model : { api : Str, query : Str, hits : Remote(List(Str), SearchErr), other : Str, other_hits : List(Str) }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(Args.first_or(args, "https://search.example.com"))

init : Str -> Model
init = |api| { api, query: "", hits: Idle, other: "", other_hits: [] }

hits_lens : Lens(Model, Remote(List(Str), SearchErr))
hits_lens = Lens.new(|m| m.hits, |m, f| { ..m, hits: f(m.hits) })

search! : Str, Io(Model) => Try(List(Str), SearchErr)
search! = |q, io|
	if q.trim() == "" {
		Ok([])
	} else {
		io.sleep!(250)?
		api = io.read!(|m| m.api)
		body = io.get_text!("${api}/?q=${q}")?
		Ok(body.split_on("\n").drop_if(|l| l == ""))
	}

show : Remote(List(Str), SearchErr) -> List(Str)
show = |r|
	match r {
		Idle => []
		Loading => ["searching..."]
		Ready(hits) => hits
		Failed(err) => ["error: ${Str.inspect(err)}"]
	}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el(
				"div",
				[],
				[
					el("input", [attr("id", "query"), Html.prop_of("value", |m| m.query), Html.on_input(|s, m| { ..m, query: s })], []),
					Html.load(|m| m.query, hits_lens, search!),
					el("label", [], [text_of(|m| Str.join_with(show(m.hits), "\n"))]),
					el(
						"input",
						[
							Html.prop_of("value", |m| m.other),
							Html.on_input_latest(
								"search",
								|s, m| { ..m, other: s },
								|s, io| {
									hits = search!(s, io)?
									io.write!(|x| { ..x, other_hits: hits })
									Ok({})
								},
							),
						],
						[],
					),
					el(
						"button",
						[
							Html.on_click_with(
								|m, ctx| {
									ctx.cancel!("search")
									m
								},
							),
						],
						[text("Stop")],
					),
					el("label", [], [text_of(|m| Str.join_with(m.other_hits, "\n"))]),
				],
			),
		],
	)
