app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Clock

# Compile check of the golden Clock.roc, and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`). The handlers with a
# `Ctx` cannot run in an `expect`: the browser tests cover them (stress).
Model : Clock.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Clock.init!(flags, ctx)

view : View(Model)
view = Clock.view

start : Model
start = { items: [{ id: 1, n: 0 }, { id: 2, n: 10 }], now: 0, resizes: 0, url: "/", query: "", polls: 0, found: "" }

# A timer tick, a window event and a URL change write the model.
expect {
	h = TestHost.start(view, start).fire_on("every", 0, "every", "1234").fire_on("window", 0, "resize", "").fire_on("url", 0, "url", "/about")
	m = h.model()
	m.now == 1234 and m.resizes == 1 and m.url == "/about" and h.lawful() and h.html().contains("<p>1234 1 /about 0 </p>")
}

# A port subscription in an item writes its item.
expect {
	h = TestHost.start(view, start).fire_on("port", 1, "port", "3")
	h.model().items.map(|it| it.n) == [0, 13] and h.lawful() and h.html().contains("<li>13<button>later</button></li>")
}

# The task nodes are live: two tasks, the second under the key.
expect {
	h = TestHost.start(view, start)
	h.count("task") == 2
}

# The op list boink emits (`Clock.ops`, for the release-ops platform flavor) is the one
# `Template.lower` makes from the view: codes, counts and texts, also in switch branches.
# A model for the branch calls (a branch gets its key in `ev`, step K1); they do not read it.
branch_model : Model
branch_model = { items: [], now: 0, resizes: 0, url: "", query: "", polls: 0, found: "" }

shape : Template(Model), U64 -> List(Str)
shape = |t, depth|
	# boink puts a label table (op 7, `n` 2) around each template root (W1) and label scopes
	# (op 7, `n` 1) around components, plain views and wide subscriptions (W3); `lower` has none.
	Template.ops_of(t).keep_if(|o| !(o.code == 7 and o.n != 0)).fold(
		[],
		|acc, o| {
			# `b` of a hole, each, switch or handler: boink puts its read or write sets there (5.11).
			b = if o.code == 10 or o.code == 8 o.b else ""
			# A subscription's `n`: boink adds its write set above the mode bits (E2).
			n = if o.code == 8 o.n.bitwise_and(7) else o.n
			line = "${o.code.to_str()} ${n.to_str()} ${o.a} ${b}"
			if o.code == 6 and depth < 4 {
				br = Box.unbox(o.branch)
				["0", "1", "2", "x"].fold(acc.append(line), |a2, k| a2.concat(shape(br({ model: Box.box(branch_model), env: [], ev: k, block: 0 }), depth + 1)))
			} else {
				acc.append(line)
			}
		},
	)

expect {
	cx = |_| Ctx.none({})
	shape(Clock.ops(cx, |_, _| {}), 0) == shape(Template.lower(view, cx), 0)
}
