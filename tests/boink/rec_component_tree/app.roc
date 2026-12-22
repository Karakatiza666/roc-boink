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
import Page
import Tree

# A component that uses itself (docs/STATEFUL_RECURSION_DESIGN.md G2): each level writes its
# node through the bind `node`, the bind `sel` passes on, and `depth` is a constant of the level.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops

start : Model
start = { tree: Tree.sample, selected: 0 }

# The handlers in document order: two for each node, `root`, `a`, `b`, `c`.

# The first render: three levels, each with its depth.
expect {
	h = TestHost.start(view, start)
	html = h.html()
	h.lawful() and html.contains("<button>root 0</button>") and html.contains("<button>a 1</button>") and html.contains("<button>c 2</button>")
}

# A toggle at level 1 (`b`) closes `b` only.
expect {
	h = TestHost.start(view, start).fire(4, "")
	html = h.html()
	h.lawful() and !html.contains("<button>c 2</button>") and html.contains("<button>a 1</button>")
}

# A select at level 2 writes the field outside the part through the bind `sel`.
expect {
	h = TestHost.start(view, start).fire(7, "")
	h.lawful() and h.html().contains("<p>4</p>") and h.html().contains("<li class=\"selected\"><button>c 2</button>")
}

# The op list: the op shape of `Template.lower` of the view.
expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(Page.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
