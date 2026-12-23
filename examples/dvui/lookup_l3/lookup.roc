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
import core.TestHost
import dvui.Dvui
import pf.Args

LoadErr : Http.Error

Model : { api : Str, query : Str, hits : Remote(Str, LoadErr) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(Args.first_or(args, "https://search.example.com"))

init : Str -> Model
init = |api| { api, query: "", hits: Idle }

search! : Str, Io(Model) => Try(Str, LoadErr)
search! = |q, io| {
	io.sleep!(250)?
	api = io.read!(|m| m.api)
	Http.get("${api}/?q=${q}").send!(io, Http.as_text)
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
		[Dvui.title("Search")],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.text_input([Dvui.id("query"), Dvui.value_of(|m| m.query), Dvui.on_input(|s, m| { ..m, query: s })]),
					Dvui.effect(|m| m.query, hits_of!),
					Dvui.label([], [Dvui.text_of(|m| Str.inspect(m.hits))]),
				],
			),
		],
	)

# Pure: which tasks the model runs, and the render law. `roc test` runs it.
expect {
	h0 = TestHost.start(view, init("http://a.test"))
	h1 = h0.fire_on("text_input#query", 0, "input", "ro")
	h2 = h1.fire_on("text_input#query", 0, "input", "roc")
	h1.tasks() == [" ro"] and h2.tasks() == [" roc"] and h2.lawful()
}
