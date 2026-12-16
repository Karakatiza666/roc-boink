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
import Route
import Routes

# The router that boink made from routes/ (RT3): `Routes.init!`, `Routes.view` and
# `Routes.ops` are the app; the expects below run it on the test host.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

# A model at `url` with the root layout's user `user`.
at : Str, Str -> Model
at = |url, user| Routes.start("${url}\n0\n${user}")

# The flags: the URL, the history index, then the root layout's `init` text.
expect {
	m = Routes.start("/about\n3\nann")
	m.route == About and m.nav.at == 3 and m.layouts.root.user == "ann"
}

# Each page under its layouts, by its URL.
expect {
	h = TestHost.start(view, at("/", "ann"))
	h.html().contains("<h1 id=\"index\">Index, ann</h1>") and h.html().contains("<span id=\"user\">ann</span>") and h.lawful()
}

expect {
	h = TestHost.start(view, at("/posts/7", "ann"))
	t = h.html()
	t.contains("<h2 id=\"title\">Post 7 at /posts/7</h2>") and t.contains("<span id=\"posts-user\">ann</span>") and h.lawful()
}

# A segment that `U64.from_str` refuses is not a post: the posts catch-all takes it.
expect {
	m = at("/posts/x/y", "ann")
	m.route == PostsRest({ rest: ["x", "y"] }) and TestHost.start(view, m).html().contains("<p id=\"posts-rest\">No post at x/y</p>")
}

# The optional segment, present and missing; a group adds no segment.
expect at("/fr/docs", "").route == LangDocs({ lang: Ok("fr") })
expect at("/docs/", "").route == LangDocs({ lang: Err(Missing) })
expect at("/login", "").route == Login

# The root catch-all.
expect {
	h = TestHost.start(view, at("/a/b%20c", "ann"))
	h.html().contains("<p id=\"not-found\">Nothing at /a/b c</p>") and h.lawful()
}

# A page writes its own state, and a layout's through its name.
expect {
	h = TestHost.start(view, at("/posts/7", "ann")).fire_on("#like", 0, "click", "")
	h.html().contains("Like (1)") and h.lawful()
}

expect {
	h = TestHost.start(view, at("/login", "")).fire_on("#login", 0, "click", "")
	m = h.model()
	m.layouts.root.user == "ann" and m.layouts.auth.tries == 1 and h.lawful()
}

# The guard: with no user the post is not shown, and the verdict sends the app to `/login`.
expect {
	m = at("/posts/7", "")
	h = TestHost.start(view, m)
	!h.html().contains("id=\"post\"") and Routes.verdict(m) == Redirect(Login) and h.lawful()
}

# A logout on the guarded page hides it at once.
expect {
	h = TestHost.start(view, at("/posts/7", "ann")).fire_on("#logout", 0, "click", "")
	!h.html().contains("id=\"post\"") and h.lawful()
}
