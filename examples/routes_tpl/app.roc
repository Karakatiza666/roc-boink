app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Route
import Routes

# The routed example (rt-router.md): boink makes `Route.roc` and the router template `Routes`
# from the tree under routes/. Pages and layouts, a typed parameter (`posts/[id=U64]`), an
# optional segment (`[[lang]]/docs`), rest segments (the not-found pages of the posts and of the
# app), a group with a layout and no segment (`(auth)`), a guarded page (`posts/new`, a `Form`
# with `<boink:leave>`), data with `{#await}` and `Http` (`/api/posts/N` of the dev server),
# typed search params (`/posts?q=..&page=..`) and `<boink:title>`. Build.roc puts the app under
# the base `/routes_tpl`, the dev server's prefix for it.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

# A model at `url` with the root layout's user `user` (the flags: the URL, the history index,
# then the root layout's `init` text).
at : Str, Str -> Model
at = |url, user| Routes.start("${url}\n0\n${user}")

expect Route.href(PostsId({ id: 3 })) == "/routes_tpl/posts/3"
expect Route.href(LangDocs({ lang: Ok("fr") })) == "/routes_tpl/fr/docs"
expect at("/routes_tpl/posts/3", "").route == PostsId({ id: 3 })
# A static segment before a typed one: `new` is not a post id.
expect at("/routes_tpl/posts/new", "").route == PostsNew
# A segment that `U64.from_str` refuses: the posts' catch-all takes it.
expect at("/routes_tpl/posts/x/y", "").route == PostsRest({ rest: ["x", "y"] })
expect at("/routes_tpl/fr/docs", "").route == LangDocs({ lang: Ok("fr") })
expect at("/routes_tpl/docs/", "").route == LangDocs({ lang: Err(Missing) })
# A group adds no segment.
expect at("/routes_tpl/login", "").route == Login
expect at("/routes_tpl/a%20b", "").route == Path({ path: ["a b"] })

# The guard: logged out, the new post is not shown, and the verdict sends the app to the login.
expect {
	m = at("/routes_tpl/posts/new", "")
	h = TestHost.start(view, m)
	!h.html().contains("id=\"new-post\"") and Routes.verdict(m) == Redirect(Login) and h.lawful()
}

expect {
	h = TestHost.start(view, at("/routes_tpl/posts/new", "ann"))
	h.html().contains("id=\"new-post\"") and h.lawful()
}

# A logout on the guarded page hides it at once.
expect {
	h = TestHost.start(view, at("/routes_tpl/posts/new", "ann")).fire_on("#logout", 0, "click", "")
	!h.html().contains("id=\"new-post\"") and h.lawful()
}
