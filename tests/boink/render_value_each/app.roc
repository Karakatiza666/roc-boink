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
import Items

# The view value in an `{#each}` item (docs/RENDER_VALUE_DESIGN.md 5.3, G3): its read closure
# reads the item and its index from the env, as an item hole does.
Model : Items.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Items.init!(flags, ctx)

view : View(Model)
view = Items.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Items.ops

start : Model
start = { rows: [{ id: 1, name: "a", n: 0 }, { id: 2, name: "b", n: 0 }], title: "T" }

# The first render: each item's values.
expect {
	h = TestHost.start(view, start)
	h.lawful() and h.html().contains("<li><button>0</button><b>0:a</b><hr>T</li><li><button>0</button><b>1:b</b><hr>T</li>")
}

# A reorder: each item reads its own item and index from the env.
expect {
	h = TestHost.start(view, start).fire(0, "")
	h.lawful() and h.html().contains("<li><button>0</button><b>0:b</b><hr>T</li><li><button>0</button><b>1:a</b><hr>T</li>")
}

# An outer name: the value of each item is new.
expect {
	h = TestHost.start(view, start).fire(1, "")
	h.lawful() and h.html().contains("<hr>U</li>") and !h.html().contains("<hr>T</li>")
}

# A write of another field of an item (`r.n`): no value is built again; the one DOM write is
# the text of the button.
expect {
	h = TestHost.start(view, start).fire(2, "")
	h.lawful() and h.writes() == 1 and h.html().contains("<button>1</button><b>0:a</b>")
}

# The op list boink emits has the shape that `Template.lower` makes from the view (label ops
# and the sets of `b` left out).
expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(Items.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
