app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [el, on_input, text]
import core.View
import core.Ctx

# A handler whose nested record update writes a field that its labels do not name
# (L2): it writes `settings.size`, and its label is `settings.lang`.
Model : { draft : Str, settings : { lang : Str, size : I64 } }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { draft: "", settings: { lang: "en", size: 12 } }

view : View(Model)
view = el("div", [], [el("input", [on_input(|v, m| { ..m, settings: { ..m.settings, size: v.count_utf8_bytes().to_i64() } }).writes("settings.lang")], [text("size")])])
