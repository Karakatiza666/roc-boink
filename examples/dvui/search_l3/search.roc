app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Io
import core.Http
import core.Ctx
import core.Remote
import core.View
import dvui.Dvui
import pf.Args
import core.TestHost

# Search as you type: 250 ms after the last key, search. A new query
# cancels the old task, in its sleep (that is the debounce) or in its request
# (aborted on its worker); a canceled task's writes are dropped, so a stale
# response can never land. No request ids, no AbortController.
# A response outside 2xx is `Status(code)`; any other failure of the request is `Failed` with its message.
SearchErr : [Canceled, Status(U16), Failed(Str)]

Model : { api : Str, query : Str, hits : Remote(List(Str), SearchErr), other : Str, other_hits : List(Str) }

main = App.{ init!, view }

## The first argument is the search API's base URL (tests point it at a
## local server).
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
	Dvui.window(
		[Dvui.title("Search"), Dvui.size(480, 480)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					# Labels: each part names the fields it reads and writes, so a write skips the
					# holes of the other parts. A task writes in the scope of what started it.
					# Declarative: the hits are a task node keyed by the query.
					Dvui.scope("query", Dvui.text_input([Dvui.id("query"), Dvui.value_of(|m| m.query), Dvui.on_input(|s, m| { ..m, query: s })])),
					Dvui.scope("query hits", Dvui.effect(|m| m.query, hits_of!)),
					Dvui.scope("hits", Dvui.lines(|m| show(m.hits))),
					# Imperative: the handler starts the task under a key; the next
					# key press replaces it, "Stop" cancels it.
					Dvui.scope(
						"other other_hits",
						Dvui.text_input([
							Dvui.value_of(|m| m.other),
							Dvui.on_input_latest(
								"search",
								|s, m| { ..m, other: s },
								|s, io| {
									hits = search!(s, io)?
									io.write!(|x| { ..x, other_hits: hits })
									Ok({})
								},
							),
						]),
					),
					Dvui.scope(
						"other",
						Dvui.button(
							[
								Dvui.on_click_with(
									|m, ctx| {
										ctx.cancel!("search")
										m
									},
								),
							],
							[Dvui.text("Stop")],
						),
					),
					Dvui.scope("other_hits", Dvui.lines(|m| m.other_hits)),
				],
			),
		],
	)

# The hits are a task node keyed by the query: each new query replaces the task.
expect {
	h0 = TestHost.start(view, init("http://a.test"))
	h1 = h0.fire_on("text_input#query", 0, "input", "ro")
	h2 = h1.fire_on("text_input#query", 0, "input", "roc")
	h0.tasks() == [" "] and h1.tasks() == [" ro"] and h2.tasks() == [" roc"] and h2.lawful()
}
