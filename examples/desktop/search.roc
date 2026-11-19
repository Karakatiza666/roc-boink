app [Model, init!, view] {
	pf: platform "../../platforms/desktop/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.Io
import core.Ctx
import core.Lens
import core.Remote
import core.View
import dvui.Dvui
import core.TestHost

# Search as you type: 250 ms after the last key, search. A new query
# cancels the old task, in its sleep (that is the debounce) or in its request
# (aborted on its worker); a canceled task's writes are dropped, so a stale
# response can never land. No request ids, no AbortController.
SearchErr : [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8]

Model : { api : Str, query : Str, hits : Remote(List(Str), SearchErr), other : Str, other_hits : List(Str) }

## The first argument is the search API's base URL (tests point it at a
## local server).
init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(arg_or(args, "https://search.example.com"))

init : Str -> Model
init = |api| { api, query: "", hits: Idle, other: "", other_hits: [] }

## The first command-line argument, or `default`.
arg_or : Str, Str -> Str
arg_or = |args, default|
	match args.split_on("\n") {
		[first, ..] if first != "" => first
		_ => default
	}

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
	Dvui.window(
		[Dvui.title("Search"), Dvui.size(480, 480)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					# Declarative: the hits are a load of the query.
					Dvui.text_input([Dvui.id("query"), Dvui.value_of(|m| m.query), Dvui.on_input(|s, m| { ..m, query: s })]),
					Dvui.load(|m| m.query, hits_lens, search!),
					lines(|m| show(m.hits)),
					# Imperative: the handler starts the task under a key; the next
					# key press replaces it, "Stop" cancels it.
					Dvui.text_input([
						Dvui.value_of(|m| m.other),
						Dvui.on_input_with(
							|s, m, ctx| {
								ctx.latest!(
									"search",
									|io| {
										hits = search!(s, io)?
										io.write!(|x| { ..x, other_hits: hits })
										Ok({})
									},
								)
								{ ..m, other: s }
							},
						),
					]),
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
					lines(|m| m.other_hits),
				],
			),
		],
	)

## A list of lines, one text.
lines : (s -> List(Str)) -> View(s)
lines = |f| Dvui.label([Dvui.wrap(Words)], [Dvui.text_of(|m| Str.join_with(f(m), "\n"))])

# The hits are a load keyed by the query: each new query replaces the task.
expect {
	h0 = TestHost.start(view, init("http://a.test"))
	h1 = h0.fire_on("text_input#query", 0, "input", "ro")
	h2 = h1.fire_on("text_input#query", 0, "input", "roc")
	h0.tasks() == [" "] and h1.tasks() == [" ro"] and h2.tasks() == [" roc"] and h2.lawful()
}
