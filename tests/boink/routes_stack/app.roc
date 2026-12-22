app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Routes

# The stack form of the router (NV4): on a mobile target the open pages are the screens of a
# stack, each with its own state, route and `nav`. The expects drive the port `boink.nav` as the
# host does.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

# The app at `url` with the user `user`.
at : Str, Str -> TestHost(Model)
at = |url, user| TestHost.start(view, Routes.start("${url}\n0\n${user}"))

# The host reports navigations on `boink.nav`, in order.
navs : TestHost(Model), List(Str) -> TestHost(Model)
navs = |h, es| es.fold(h, |acc, e| acc.fire_on("port", 0, "port", e))

ids : TestHost(Model) -> List(U64)
ids = |h| h.model().stack.map(|e| e.id)

# The first model: one entry, the page of the URL.
expect {
	h = at("/posts/1", "ann")
	ids(h) == [0] and h.model().made == 1 and h.html().contains("post 1 likes 0 url /posts/1 at 0") and h.lawful()
}

# A push covers the page: it stays, with its state and the URL of its own entry; the new page is on top.
expect {
	h = navs(at("/posts/1", "ann").fire_on("#like", 0, "click", ""), ["push\n1\n/posts/2"])
	t = h.html()
	ids(h) == [0, 1] and t.contains("post 1 likes 1 url /posts/1 at 0") and t.contains("post 2 likes 0 url /posts/2 at 1") and h.lawful()
}

# A pop drops the entries above its target; the page below shows again with its state.
expect {
	h = navs(at("/posts/1", "ann").fire_on("#like", 0, "click", ""), ["push\n1\n/posts/2", "push\n2\n/", "pop\n0\n/posts/1"])
	t = h.html()
	ids(h) == [0] and t.contains("post 1 likes 1 url /posts/1 at 0") and !t.contains("post 2") and h.lawful()
}

# A replace with the same route (a new query) keeps the entry and its state; another route is a new entry.
expect {
	h = navs(at("/posts/1", "ann").fire_on("#like", 0, "click", ""), ["replace\n0\n/posts/1?x=2"])
	ids(h) == [0] and h.html().contains("post 1 likes 1 url /posts/1?x=2 at 0") and h.lawful()
}

expect {
	h = navs(at("/posts/1", "ann").fire_on("#like", 0, "click", ""), ["replace\n0\n/posts/3"])
	ids(h) == [1] and h.model().made == 2 and h.html().contains("post 3 likes 0 url /posts/3 at 0") and h.lawful()
}

# A held navigation is the question of the top page only; `stay` ends it, and a push clears it from the page it covers.
expect {
	h = navs(at("/posts/1", "ann"), ["push\n1\n/posts/2", "held\npop\n0\n/posts/1"])
	t = h.html()
	t.contains("post 2 likes 0 url /posts/2 at 1 asks") and !t.contains("at 0 asks") and !navs(h, ["stay"]).html().contains("asks") and !navs(h, ["push\n2\n/posts/5"]).html().contains("asks") and h.lawful()
}

# The guard effect reads the top entry: a guarded page pushed with no user is not shown and sends the app home.
expect {
	h = navs(at("/", ""), ["push\n1\n/secret"])
	Routes.verdict(h.model()) == Redirect(Index) and !h.html().contains("secret of") and h.html().contains("home opened 0 url / at 0") and h.lawful()
}

expect {
	h = navs(at("/", "ann"), ["push\n1\n/secret"])
	Routes.verdict(h.model()) == Show and h.html().contains("secret of ann") and h.lawful()
}

# The root layout shows the URL of the top entry; a layout below the root is in each of its screens.
expect {
	t = navs(at("/posts/1", "ann"), ["push\n1\n/posts/2"]).html()
	t.contains("user ann at /posts/2") and t.split_on("posts seen 0").len() == 3
}
