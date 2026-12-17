app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Lines

# Compile check of the golden Lines.roc, and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`): a lazy each over a value with `iter`
# (IT1), `{#each rows.iter() as r, i (r.id) lazy}`: read-only items, the list made from its source.
Model : Lines.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Lines.view

start : Model
start = { rows: (0.U64..<80).iter().map(|i| { id: i, label: "l${i.to_str()}" }).collect() }

# The text of the rows of a render.
rows : TestHost(m) -> List(Str)
rows = |h| TestHost.html(h).split_on("<li>").drop_first(1).map(|p| p.split_on("</li>").first() ?? "")

expect {
	h = TestHost.start(view, start)
	rows(h).len() == 50
		and rows(h).first() == Ok("0: l0")
		and rows(h).last() == Ok("49: l49")
		and h.range("ul") == Ok({ start: 0, end: 50, len: 80, pinned: Err(None) })
		and h.lawful()
}

# A scroll: the index is the place in the list the source makes.
expect {
	h = TestHost.start(view, start).scroll("ul", 70, 10)
	rows(h) == (70.U64..<80).iter().map(|i| "${i.to_str()}: l${i.to_str()}").collect()
		and h.range("ul") == Ok({ start: 70, end: 80, len: 80, pinned: Err(None) })
		and h.lawful()
}
