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

# RT3: optional and typed segments, a layout below a parameter, guards at two levels, and the
# not-found route of a tree with no catch-all page.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

at : Str, Str -> Model
at = |url, user| Routes.start("${url}\n0\n${user}")

# A typed optional segment: present, missing, and refused (`x` is no U64: not found).
expect Route.parse("/5/items") == NItems({ n: Ok(5) })
expect Route.parse("/items") == NItems({ n: Err(Missing) })
expect Route.parse("/x/items") == NotFound("/x/items")
expect Route.href(NItems({ n: Ok(5) })) == "/5/items" and Route.href(NItems({ n: Err(Missing) })) == "/items"

# A static segment wins over a parameter; a URL no page matches is `NotFound` with its path.
expect Route.parse("/new") == New and Route.parse("/en") == Lang({ lang: "en" })
expect Route.parse("/a/b/c?q=1") == NotFound("/a/b/c")

# Percent-encoding: `href` encodes a `Str` parameter, `parse` decodes it.
expect Route.href(LangAbout({ lang: "a/b c" })) == "/a%2Fb%20c/about" and Route.parse("/a%2Fb%20c/about") == LangAbout({ lang: "a/b c" })

# The layout below `[lang]` gets its parameters, and its state outlives its pages.
expect {
	h = TestHost.start(view, at("/en/about", "ann"))
	t = h.html()
	t.contains("<span id=\"lang-name\">en</span>") and t.contains("<p id=\"lang-about\">About in en, seen 0</p>") and h.lawful()
}

# Guards, root layout down: the layout's guard first, then the page's.
expect Routes.verdict(at("/xx/about", "")) == Redirect(Index)
expect Routes.verdict(at("/en/about", "")) == Redirect(New)
expect Routes.verdict(at("/en/about", "ann")) == Show
expect Routes.verdict(at("/xx", "ann")) == Redirect(Index)

# A not-found URL shows the root layout with no page in it.
expect {
	h = TestHost.start(view, at("/a/b/c", ""))
	t = h.html()
	t.contains("<span id=\"route\">/a/b/c</span>") and !t.contains("<p ") and !t.contains("<h1") and h.lawful()
}

# A route with an optional parameter, built outside `Route.roc`: with an annotation, without one,
# and from a parameter. The index page links to `/5/items` and `/items` the same way.
seven : Route
seven = NItems({ n: Ok(7) })

missing = NItems({ n: Err(Missing) })

link : Try(U64, [Missing]) -> Str
link = |n| Route.href(NItems({ n: n }))

expect Route.href(seven) == "/7/items" and Route.href(missing) == "/items" and link(Ok(3)) == "/3/items" and link(Err(Missing)) == "/items"
expect {
	h = TestHost.start(view, at("/", ""))
	t = h.html()
	t.contains("href=\"/5/items\"") and t.contains("href=\"/items\"")
}
