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
import Shop

# Compile check of the golden Shop.roc and Counter.roc, and expects on the test
# host (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Shop.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Shop.init!(flags, ctx)

view : View(Model)
view = Shop.view

start : Model
start = {
	items: [{ id: 1, name: "apple", tally: { count: 0, step: 1 } }, { id: 2, name: "kiwi", tally: { count: 0, step: 2 } }],
	filter: "",
	flash: "",
	total: { count: 0, step: 5 },
	plain: { n: 0 },
}

# A snippet argument that is a path is written through: the second input writes `flash`.
expect {
	h = TestHost.start(view, start).fire_on("input", 1, "input", "hi")
	h.model().flash == "hi" and h.lawful()
}

# `{#key filter as f}`: the block remounts with the new key.
expect {
	h = TestHost.start(view, start).fire_on("input", 0, "input", "ap")
	h.model().filter == "ap" and h.lawful() and h.html().contains("<p>Filter: ap</p>")
}

# The component at the root writes `total` through its scope.
expect {
	h = TestHost.start(view, start).fire_on("button.inc", 0, "click", "")
	h.model().total.count == 5 and h.lawful()
}

# The component in an item writes the item's `tally`; its prop reads the item.
expect {
	h = TestHost.start(view, start).fire_on("button.inc", 2, "click", "").fire_on("button.dec", 1, "click", "")
	m = h.model()
	m.items.map(|it| it.tally.count) == [-1, 2] and m.total.count == 0 and h.lawful() and h.html().contains("<b>kiwi: 2</b>")
}

# The component's own input writes `step` of the item.
expect {
	h = TestHost.start(view, start).fire_on("input", 3, "input", "7").fire_on("button.inc", 1, "click", "")
	h.model().items.map(|it| it.tally.count) == [7, 0] and h.lawful()
}

# The index of an item and a snippet with a value argument.
expect {
	h = TestHost.start(view, start)
	html = h.html()
	html.contains("<li class=\"even\">1. apple<em class=\"badge\">5</em>") and html.contains("2. kiwi<em class=\"badge\">4</em>")
}

# A plain layer 3 view on a part of the model.
expect {
	h = TestHost.start(view, start).fire_on("button.plain", 0, "click", "").fire_on("button.plain", 0, "click", "")
	h.model().plain.n == 2 and h.lawful() and h.html().contains("<button class=\"plain\">2</button>")
}

# The op list boink emits (`Shop.ops`, for the release-ops platform flavor) is the one
# `Template.lower` makes from the view: codes, counts and texts, also in switch branches.
shape : Template(Model), U64 -> List(Str)
shape = |t, depth|
	# boink puts a label table (op 7, `n` 2) around each template root (W1) and label scopes
	# (op 7, `n` 1) around components, plain views and wide subscriptions (W3); `lower` has
	# only the index mark of the view (IX1, C11), as op 7 `n` 0 with the label `\u(1)# ...`.
	Template.ops_of(t).keep_if(|o| !(o.code == 7 and (o.n != 0 or o.a.starts_with("\u(1)#")))).fold(
		[],
		|acc, o| {
			# `b` of a hole, each, switch or handler: boink puts its read or write sets there (5.11).
			b = if o.code == 10 or o.code == 8 o.b else ""
			# A subscription's `n`: boink adds its write set above the mode bits (E2).
			n = if o.code == 8 o.n.bitwise_and(7) else o.n
			line = "${o.code.to_str()} ${n.to_str()} ${o.a} ${b}"
			if o.code == 6 and depth < 4 {
				br = Box.unbox(o.branch)
				["0", "1", "2", "x"].fold(acc.append(line), |a2, k| a2.concat(shape(br({ model: Box.box(start), env: [], ev: k, block: 0 }), depth + 1)))
			} else {
				acc.append(line)
			}
		},
	)

expect {
	cx = |_| Ctx.none({})
	shape(Shop.ops(cx, |_, _| {}), 0) == shape(Template.lower(view, cx), 0)
}
