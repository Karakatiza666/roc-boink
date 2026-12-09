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
import Raw

# Compile check of the golden Raw.roc: the contents of `<style>` and of a `<script>` in an
# element are static text, verbatim (the schema's `raw_content`, docs/BOINK_SCHEMA.md 13).
Model : Raw.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Raw.init!(flags, ctx)

view : View(Model)
view = Raw.view

css : Str
css = "\n\t\t.card > p { color: red; }\n\t\t.card::after { content: \"{name} &amp; \$x <b>\"; }\n\t"

# The braces, `&amp;`, `$` and `<b>` stay as written; only `{name}` in the `<p>` is a hole.
expect {
	h = TestHost.start(view, { name: "Ann" })
	h.lawful() and h.html().contains("<style>${css}</style>") and h.html().contains("<script type=\"module\">if (a < b) { f(`\${a}`) }</script>") and h.html().contains("<p class=\"card\">Ann</p>")
}

# The ops: code, n, a, b, without boink's label ops (code 7, n not 0) and the read mask in
# `b` of a text hole (code 3) (docs/BOINK_WRITES.md W3): `Template.lower` has no labels.
data : Template(Model) -> List((U8, U32, Str, Str))
data = |t| Template.ops_of(t).keep_if(|o| !(o.code == 7 and o.n != 0)).map(|o| (o.code, o.n, o.a, if o.code == 3 "" else o.b))

# The op list boink emits (`Raw.ops`) is the one `Template.lower` makes from the view, and the
# style text is one static text op (code 2).
expect {
	cx = |_| Ctx.none({})
	got = data(Raw.ops(cx, |_, _| {}))
	got == data(Template.lower(view, cx)) and got.contains((2, 0, css, ""))
}
