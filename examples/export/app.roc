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

# A documentation site as static export (`.export` in Build.roc): `boink build` writes an HTML
# file for each URL. The pages are under routes/, their text is Markdown in content/. Nothing in
# this file is about export.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

# A model at `url` (the flags: the URL, the history index, then the root layout's `init` text).
at : Str -> Model
at = |url| Routes.start("${url}\n0\n")

expect Route.href(DocsSlug({ slug: "start" })) == "/export/docs/start"
expect at("/export/docs/start").route == DocsSlug({ slug: "start" })
expect at("/export/nothing").route == Path({ path: ["nothing"] })

# The text of a page, and the menu.
expect {
	h = TestHost.start(view, at("/export/docs/start"))
	h.html().contains("Get started") and h.html().contains("href=\"/export/docs/writing\"") and h.lawful()
}

# The button in the text of a Markdown page, and the button of the layout.
expect {
	h = TestHost.start(view, at("/export/docs/live")).fire_on(".clicker", 0, "click", "")
	h.html().contains("Clicks: 1") and h.lawful()
}

expect {
	h = TestHost.start(view, at("/export/docs/start")).fire_on("#large", 0, "click", "")
	h.html().contains("class=\"large\"") and h.lawful()
}
