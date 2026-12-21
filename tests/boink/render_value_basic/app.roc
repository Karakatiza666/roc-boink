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
import Basic

# The view value `{@render e}` (docs/RENDER_VALUE_DESIGN.md 5, G1): at the root of an app, in an
# `{#if}`, in a `{#key}` and in an `{#await}` part. Its key is the tuple of the values `e` reads.
Model : Basic.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Basic.init!(flags, ctx)

view : View(Model)
view = Basic.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Basic.ops

start : Model
start = { title: "A", items: ["x", "y"], other: 0, open: Bool.True, tag: "t" }

# The first render: each value at its place; the handler of `button` is left out (D8).
expect {
	h = TestHost.start(view, start)
	html = h.html()
	h.lawful() and html.contains("<div class=\"card\"><h2>A</h2><ul><li>x</li><li>y</li></ul></div>") and html.contains("<button>t</button>") and html.contains("<i>t</i>")
}

# A write of a name the value reads: a new view (PV4).
expect {
	h = TestHost.start(view, start).fire(0, "")
	h.lawful() and h.html().contains("<h2>B</h2>") and !h.html().contains("<h2>A</h2>")
}

# A write of another field: no value is built again. The one DOM write is the text of `{other}`
# (a value built again would mount its child: more writes).
expect {
	h = TestHost.start(view, start).fire(1, "")
	h.lawful() and h.writes() == 1 and h.html().contains("<p>1</p>")
}

# A write of `tag`: the two values that read it are new.
expect {
	h = TestHost.start(view, start).fire(2, "")
	h.lawful() and h.html().contains("<button>u</button>") and h.html().contains("<i>u</i>")
}

# The op list: each value is one op 16 in the child form (`n` 0), with its place in `a` and its
# read set in `b`.
expect {
	got = Template.ops_of(Basic.ops(|_| Ctx.none({}), |_, _| {})).keep_if(|o| o.code == 16).map(|o| (o.n, o.a, o.b))
	got == [(0, "Basic.boink:34:2", "9"), (0, "Basic.boink:36:3", "4")]
}

# The op list boink emits has the shape that `Template.lower` makes from the view: the same op
# codes and `n` (label ops and the sets of `b` left out; `a` of op 16 is the place).
expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(Basic.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
