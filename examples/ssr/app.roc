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
import html.Html
import Route
import Routes
import Docs

# The browser half of the SSR example (docs/BOINK_CONSOLIDATE.md DP1, rt-router.md 9): the
# server (server.roc) renders Routes.view of Routes.start(flags) and embeds the flags
# string; this app builds its model from that same string, so the runtime adopts the
# server's nodes (mount({ hydrate: true }) in client/boot.js). The router is the one boink
# made from routes/ (RT3). `ops` makes this a build of the template's op list (`main` gives
# `ops`, on the check and the release platform).
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

# The model of a request, from the flags the server writes: the URL, the history index, the
# note of the server.
at : Str -> Model
at = |url| Routes.start("${url}\n0\nm")

page_of : Str -> Str
page_of = |url| Html.render(view, at(url))

expect Routes.start("/items/3\n0\nm").route == ItemsN({ n: 3 })
expect page_of("/items/3").contains("<li id=\"item-3\">item 3</li>") and !page_of("/items/3").contains("item-4")
expect page_of("/items/5?name=Bo").contains("<li id=\"item-5\">item 5</li>")
expect !page_of("/items/99").contains("item-21") and page_of("/items/99").contains("item-20")
# A segment that is not a number is not an items page: the catch-all takes it.
expect at("/items/x").route == Path({ path: ["items", "x"] })
expect page_of("/items/x").contains("<p id=\"not-found\">") and page_of("/items/x").contains("Nothing at /") and !page_of("/items/x").contains("id=\"items\"")
expect at("/").route == Index and at("/items/3/").route == ItemsN({ n: 3 })
expect page_of("/").contains("Hello, world!")
expect page_of("/?name=Ada+L%26B").contains("Hello, Ada L&amp;B!")
expect page_of("/a%3Cb").contains("<p id=\"path\">/a&lt;b</p>")
# The render escapes what came from the request: text and attribute values.
expect {
	html = page_of("/items/2?name=%22%3E%3Cimg%3E")
	html.contains("title=\"&quot;&gt;&lt;img&gt;\"") and html.contains("Hello, \"&gt;&lt;img&gt;!") and !html.contains("<img")
}
# The server renders the `{#await}` as its pending part: no task runs in Html.render.
expect {
	html = page_of("/greet?name=Bo")
	html.contains("<span id=\"greet-wait\">Greeting Bo</span>") and !html.contains("greet-ok") and !html.contains("greet-err")
}
# The title of the page: the last `<boink:title>` of the page shows (`Html.title_of`).
expect Html.title_of(view, at("/")) == "Boink SSR"
expect Html.title_of(view, at("/items/3")) == "Items 3"
expect Html.title_of(view, at("/nope")) == "Not found"
# The head tags of the page (`Html.head_of`): a page's `<boink:head>` wins over the layout's
# for the same `name`. The rendered page has nothing of them.
expect Html.head_of(view, at("/")) == "<meta name=\"description\" content=\"The SSR example of Boink\" data-boink-head>\n"
expect Html.head_of(view, at("/items/3")) == "<meta name=\"description\" content=\"3 items, rendered on the server\" data-boink-head>\n"
expect !page_of("/items/3").contains("<meta") and !page_of("/items/3").contains("boink:head")
# The guard: logged out, the account page is a redirect to the login page, and its body is not rendered.
expect Routes.verdict(at("/account")) == Redirect(Login) and !page_of("/account").contains("id=\"account\"")
expect Routes.verdict(at("/items/3")) == Show and Routes.verdict(at("/login")) == Show
expect Route.href(Login) == "/login"
# Views built from data (`{@render e}`): the page of the value form prints the same nodes the
# browser mounts, in the component and in the `{#match}` case, with no marker around them.
expect {
	html = page_of("/values")
	html.contains("<div id=\"card\"><article id=\"doc-card\"><h2>Doc card</h2><p>Text of card.</p></article></div>") and html.contains("<article id=\"doc-first\">") and !html.contains("id=\"hidden\"")
}
expect page_of("/gallery").contains("<article id=\"doc-gallery\"><h2>Doc gallery</h2><p>Text of gallery.</p></article>") and !page_of("/gallery").contains("doc-card")
expect Html.title_of(view, at("/values")) == "Values" and Html.title_of(view, at("/gallery")) == "Gallery"
# Data that tries to run (H4): the render leaves out the URL, the handler attributes (any case) and the
# handler, refuses the tag name with a space, and escapes the text. The `script` tag of data is printed
# as raw text that cannot end its element (`Html.render` of a view that is not a value form); the
# value form `{@render e}` leaves the `script` out (View.stateless), so the page has none.
expect {
	html = Html.render(Docs.unsafe("<script>x</script>"), {})
	html == "<div id=\"unsafe\"><a id=\"u-link\">link</a><b id=\"u-click\">click</b><i id=\"u-error\">error</i><script id=\"u-script\">document.title = 'ran'</script><boink-refused id=\"u-name\">name</boink-refused><p id=\"u-text\">&lt;script&gt;x&lt;/script&gt;</p><button id=\"u-handler\">handler</button></div>"
}
expect {
	html = page_of("/unsafe")
	html.contains("<p id=\"u-text\">&lt;script&gt;document.title = 'ran'&lt;/script&gt;</p>") and !html.contains("javascript:") and !html.contains("onclick") and !html.contains("ONERROR") and !html.contains("onerror") and !html.contains("<script id=") and !html.contains("u-script") and html.contains("<template></template>")
}
# Server render of a view that is 512, 513 and 1,000 elements deep: plain recursion in Roc, no crash
# (PV9). The page keeps 512 levels (the cap of the engine): the element below them is left out.
expect Html.render(Docs.nest(512), {}).contains("<b>bottom</b>")
expect !Html.render(Docs.nest(513), {}).contains("bottom")
expect !Html.render(Docs.nest(1000), {}).contains("bottom")
