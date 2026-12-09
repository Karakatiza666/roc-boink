app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Rc

# Compile check of the golden Rc.roc: the contents of `<style>` and of a `<script>` in an
# element are static text, verbatim (the schema's `raw_content`, docs/BOINK_SCHEMA.md 13).
Model : Rc.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rc.init!(flags, ctx)


view : View(Model)
view = Rc.view

# HE1 (docs/TEMPLATES_DESIGN.md 7): text holes in `title` and `textarea`, holes in the
# attributes of an `iframe` and `{name}` in a `style` of a `template` (static text) compile.
expect {
	h = TestHost.start(view, { name: "Ann", page: "<p>hi</p>" })
	html = h.html()
	h.lawful() and html.contains("<title>Ann</title>") and html.contains("<textarea>Ann</textarea>") and html.contains("srcdoc=\"&lt;p&gt;hi&lt;/p&gt;\"") and html.contains("content: \"{name}\";")
}
