app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.Lens
import core.Remote
import core.View
import core.TestHost
import dvui.Dvui
import pf.Args

LoadErr : [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8]

Model : { api : Str, query : Str, hits : Remote(Str, LoadErr) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(Args.first_or(args, "https://search.example.com"))

init : Str -> Model
init = |api| { api, query: "", hits: Idle }

hits_lens : Lens(Model, Remote(Str, LoadErr))
hits_lens = Lens.new(|m| m.hits, |m, f| { ..m, hits: f(m.hits) })

search! : Str, Io(Model) => Try(Str, LoadErr)
search! = |q, io| {
	io.sleep!(250)?
	api = io.read!(|m| m.api)
	io.get_text!("${api}/?q=${q}")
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
					Dvui.load(|m| m.query, hits_lens, search!),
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
