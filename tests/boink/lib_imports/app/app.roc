app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	site: "../site/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.TestHost
import core.View
import /lib/functions/Fmt
import /lib/ui/Home

Model : Home.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Home.init!(args, ctx)

view : View(Model)
view = Home.view

start : TestHost(Model)
start = TestHost.start(view, { n: 1, open: Bool.False, seen: "" })

# Two components have the tag `Badge`: the one of lib/ui/ beside Home, and the one of lib/misc/.
expect start.html().contains("<i class=\"ui\">1</i>")
expect start.html().contains("<b class=\"misc\">[a note] </b>")
# Card of lib/ui/ has the `Badge` of its own import.
expect start.html().contains("<h2 id=\"toggle\"><b class=\"misc\">[a note] one</b></h2>")

# The bind and the slots of the component go through the name after `as`.
expect !start.html().contains("<em>")
expect start.fire_on("#toggle", 0, "click", "").html().contains("<em>[2]</em>")

# The package at the key `site`, and the module of the directory pkg/site/.
expect start.html().contains("<u>banner</u><s>(banner)</s>")
expect start.html().contains("<p>[thing]</p>")
expect Fmt.twice(4) == "[8]"
