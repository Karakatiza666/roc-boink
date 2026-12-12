app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Routes

# Compile check of the route files (RT2) under a router template in the shape RT3 makes, and
# expects on the test host: the binds of page and layout state, the layout names in a page,
# the router's props, and handlers with the root's `Ctx`.
Model : Routes.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| Routes.start(flags)

view : View(Model)
view = Routes.view

post : Model
post = {
	..Routes.start("/posts/7"),
	layouts: { root: { user: "ann", count: 1 }, posts: { filter: "", tags: ["a", "b"] } },
}

likes : Model -> I64
likes = |m| match m.page {
	PostsTree(PostsId(_, s)) => s.likes
	_ => -1
}

# The page reads its params, `nav` and its state; the layouts read theirs.
expect {
	h = TestHost.start(view, post)
	t = h.html()
	t.contains("<h2 id=\"title\">Post 7 at /posts/7</h2>")
	and t.contains("<span id=\"posts-user\">ann</span>")
	and t.contains("<span id=\"user\">ann</span>")
	and t.contains("<span id=\"is-index\">post</span>")
	and h.lawful()
}

# A pure handler of the page writes its own field, in the page union of the router's model.
expect {
	h = TestHost.start(view, post).fire_on("#like", 0, "click", "")
	likes(h.model()) == 1 and h.html().contains("Like (1)") and h.lawful()
}

# A page writes the state of a layout above it through its name.
expect {
	h = TestHost.start(view, post).fire_on("#set-user", 0, "click", "")
	h.model().layouts.root.user == "from-page" and h.html().contains("<span id=\"user\">from-page</span>") and h.lawful()
}

# The guard of the page hides it when the root layout's user logs out.
expect {
	h = TestHost.start(view, post).fire_on("#logout", 0, "click", "")
	!h.html().contains("id=\"post\"") and h.lawful()
}

# A handler with the root's `Ctx` in a page is an act that needs it: the pure step stops there.
expect {
	h = TestHost.start(view, post)
	match id_nodes(h.dom(), "load") {
		[n, ..] =>
			match TestHost.dispatch_given(h, n, "click", "", []) {
				Err(NeedsCtx(_)) => Bool.True
				_ => Bool.False
			}
		_ => Bool.False
	}
}

id_nodes : List(TestHost.Node), Str -> List(U64)
id_nodes = |ns, id| ns.join_map(|n| match n {
	El(e) => (if e.attrs.contains(("id", id)) [e.node] else []).concat(id_nodes(e.children, id))
	_ => []
})

# The index page, under the root layout only.
expect {
	h = TestHost.start(view, { ..Routes.start("/"), layouts: { root: { user: "bo", count: 0 }, posts: { filter: "", tags: ["a", "b"] } } })
	h.html().contains("<h1 id=\"index\">Index, bo</h1>") and h.lawful()
}
