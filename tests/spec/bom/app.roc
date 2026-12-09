app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, el, on_click, prop_of, show, style_of, text, text_of]
import core.View
import core.Ctx

# A string that starts with U+FEFF keeps it in a page (tests/spec/specs/bom.scm): in a text, a
# value, the name of an attribute and of a style property. A name without it is another name.
Model : { on : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { on: Bool.False }

bom : Str
bom = "\u(feff)"

on_text : Bool -> Str
on_text = |on| if (on) "${bom}on" else "off"

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "on"), on_click(|m| { on: !m.on })], [text("on")]),
			el("b", [attr("id", "value"), attr_of("title", |m| on_text(m.on))], [text_of(|m| on_text(m.on))]),
			el("input", [attr("id", "field"), prop_of("value", |m| on_text(m.on))], []),
			el("iframe", [attr("id", "name"), attr_of("${bom}srcdoc", |_| "<script>top.document.title='ran'</script>")], []),
			el("p", [attr("id", "style"), style_of("${bom}color", |_| "rgb(1, 2, 3)")], []),
			show(|m| m.on, el("b", [attr("id", "static"), attr("title", "${bom}on")], [text("${bom}on")])),
		],
	)
