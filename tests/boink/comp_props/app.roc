app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Page

# B3: a literal of a prop has the type that `Props` declares, at a use in an app template, in an
# item and in a component, also when the component only passes the prop on.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

start : Model
start = { n: 1, rows: [{ id: 6, n: 2 }] }

page : Str
page = TestHost.start(view, start).html()

expect page.contains("<p aria-level=\"3\" title=\"T\">")
expect page.contains("<i>-3</i> <i>1.5</i> <i>on</i> <i>none</i>")
expect page.contains("<b>page 2</b>")
expect page.contains("<u>5 a+b</u>")
expect page.contains("<s>1</s><s>2</s>")
expect page.contains("<em>f3 9 3 calm</em>")
expect page.contains("<p aria-level=\"12\" title=\"row 6\">")
expect page.contains("<b>page 3</b>")
expect page.contains("<p aria-level=\"4\" title=\"\">")
expect page.contains("<i>1</i> <i>2</i> <i>off</i> <i>8</i>")
expect page.contains("<em>4 1 2 loud</em>")
expect TestHost.start(view, start).lawful()
