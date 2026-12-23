app [Model, main] {
	pf: platform "../../../../platforms/blitz/main.roc",
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
}

import core.App
import core.Io
import core.Http
import core.Ctx
import core.Remote
import core.View
import html.Html exposing [attr, el, text, text_of]
import pf.Args

# Milestone M1: examples/dvui/search_l3/search.roc with an html view (tests/dvui/sched/search.scm).
# The task logic is the DVUI example's, unchanged. View: text_input -> input, lines ->
# label (the lines joined by "\n"), column -> div, window -> main.
# A response outside 2xx is `Status(code)`; any other failure of the request is `Failed` with its message.
SearchErr : [Canceled, Status(U16), Failed(Str)]

Model : { api : Str, query : Str, hits : Remote(List(Str), SearchErr), other : Str, other_hits : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(Args.first_or(args, "https://search.example.com"))

init : Str -> Model
init = |api| { api, query: "", hits: Idle, other: "", other_hits: [] }

search_err : Http.Error -> SearchErr
search_err = |e|
	match e {
		Canceled => Canceled
		HttpErr(Status(r)) => Status(r.status)
		other => Failed(Http.message(other))
	}

search! : Str, Io(Model) => Try(List(Str), SearchErr)
search! = |q, io|
	if q.trim() == "" {
		Ok([])
	} else {
		io.sleep!(250)?
		api = io.read!(|m| m.api)
		body = Http.get("${api}/?q=${q}").send!(io, Http.as_text).map_err(search_err)?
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

# The hits follow the query: a new query cancels the running search (a keyed task node,
# `effect`), so a stale answer never lands. (`View.load` keeps answers in a `Loaded` cache instead.)
hits_of! : Str, Io(Model) => Try({}, [Canceled])
hits_of! = |q, io| {
	io.write!(|m| { ..m, hits: Loading })
	match search!(q, io) {
		Ok(v) => io.write!(|m| { ..m, hits: Ready(v) })
		Err(Canceled) => {}
		Err(err) => io.write!(|m| { ..m, hits: Failed(err) })
	}
	Ok({})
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
					# Labels (as examples/dvui/search_l3/search.roc): each part names the fields it reads and
					# writes, so a write skips the holes of the other parts. A task writes in the
					# scope of what started it.
					Html.scope("query", el("input", [attr("id", "query"), Html.prop_of("value", |m| m.query), Html.on_input(|s, m| { ..m, query: s })], [])),
					Html.scope("query hits", Html.effect(|m| m.query, hits_of!)),
					Html.scope("hits", el("label", [], [text_of(|m| Str.join_with(show(m.hits), "\n"))])),
					Html.scope(
						"other other_hits",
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
					),
					Html.scope(
						"other",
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
					),
					Html.scope("other_hits", el("label", [], [text_of(|m| Str.join_with(m.other_hits, "\n"))])),
				],
			),
		],
	)
