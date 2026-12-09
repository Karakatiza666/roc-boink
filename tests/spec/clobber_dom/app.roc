app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Anim
import html.Html exposing [attr, attr_of, bool_of, class, class_of, each, el, on_click, on_click_with, on_submit, on_with, prop_of, show, style_of, switch, text, text_of]
import core.View
import core.Lens
import core.Ctx

# The parts of the runtime that read and write a form whose field has the name of a property
# (tests/spec/specs/clobber_dom.scm): a field is a property of its form, in front of the form's
# own. A form of `#forms` is an item of a list, with an animated list in it; its field's name is
# a hole. A form of `#fixed` is in a template with its field, at the root of a block that plays
# a css transition. With flags: the one name.
Form : { id : Str, hot : Bool, rows : List(Str) }

Model : { name : Str, forms : List(Form), shown : Bool, sent : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	{ name: flags, forms: forms_of(flags), shown: Bool.True, sent: "" }
}

all : List(Str)
all = [
	# Node and EventTarget.
	"parentNode",
	"parentElement",
	"childNodes",
	"firstChild",
	"lastChild",
	"nextSibling",
	"previousSibling",
	"nodeType",
	"nodeName",
	"isConnected",
	"insertBefore",
	"appendChild",
	"removeChild",
	"contains",
	"textContent",
	"ownerDocument",
	"getRootNode",
	"addEventListener",
	# Element.
	"localName",
	"tagName",
	"namespaceURI",
	"attributes",
	"getAttribute",
	"setAttribute",
	"removeAttribute",
	"toggleAttribute",
	"hasAttribute",
	"querySelectorAll",
	"matches",
	"closest",
	"append",
	"before",
	"after",
	"remove",
	"replaceWith",
	"replaceChildren",
	"children",
	"animate",
	"getAnimations",
	"getBoundingClientRect",
	"scrollTop",
	"clientHeight",
	"assignedSlot",
	# HTMLElement and the form.
	"style",
	"inert",
	"focus",
	"dataset",
	"hidden",
	"content",
	"data",
	"host",
	"elements",
	"value",
	"type",
	"open",
	"id",
	"setSelectionRange",
	"selectionStart",
	# The runtime's own.
	"__boink",
	"__boinkLeaving",
	"__boinkMotion",
	"__boinkPhase",
	"__boinkFixed",
	"__boinkFlip",
	"__boinkClone",
]

names_of : Str -> List(Str)
names_of = |name| if (name == "") all else [name, "plain"]

forms_of : Str -> List(Form)
forms_of = |name| names_of(name).map(new_form)

new_form : Str -> Form
new_form = |id| { id, hot: Bool.False, rows: ["a", "b", "c"] }

forms_lens : Lens(Model, List(Form))
forms_lens = Lens.new(|m| m.forms, |m, f| { ..m, forms: f(m.forms) })

rows_lens : Lens(Form, List(Str))
rows_lens = Lens.new(|f| f.rows, |f, g| { ..f, rows: g(f.rows) })

flip : Anim
flip = Anim.flip({ duration: 30, easing: "linear" })

fade : Anim
fade = Anim.fade({ duration: 300, easing: "linear" })

form : View(Form)
form =
	el(
		"form",
		[
			class_of(|f| if (f.hot) "hot" else "cold"),
			attr_of("data-n", |f| f.id),
			bool_of("draggable", |f| f.hot),
			prop_of("title", |f| if (f.hot) "t" else ""),
			attr_of("href", |f| if (f.hot) "javascript:a" else "/a"),
			style_of("color", |f| if (f.hot) "red" else "blue"),
			Html.animate(flip),
			Html.transition(fade),
		],
		[
			el("input", [attr_of("name", |f| f.id)], []),
			el("ul", [], [each(rows_lens, |r| r, el("li", [Html.animate(flip), Html.transition(fade)], [text_of(|r| r)]))]),
			each(rows_lens, |r| r, el("i", [], [text_of(|r| r)])),
			show(|f| f.hot, el("b", [], [])),
			text_of(|f| f.id),
		],
	)

fixed : Str -> View(Model)
fixed = |name|
	show(
		|m| m.shown,
		el("form", [class("fixed"), attr("tabindex", "-1"), attr_of("title", |m| m.sent), on_with("focus", |_, m, _| { ..m, sent: "focused" }), Html.transition(Anim.css({}))], [el("input", [attr("name", name)], []), el("p", [], [text_of(|m| m.sent)])]),
	)

# A submit gives the value of the first text field of the form.
sender : Str -> View(Model)
sender = |name| el("form", [on_submit(|v, m| { ..m, sent: "${name} ${v}" })], [el("input", [attr("name", name), attr("value", "v")], []), el("button", [attr("id", "submit-${name}")], [text("submit")])])

# The data of a pointer event and of a scroll, whose target is the form.
box : Str -> View(Model)
box = |name|
	el(
		"form",
		[
			attr("id", "box-${name}"),
			attr("style", "height: 20px; width: 40px; overflow: scroll"),
			on_with("pointerdown", |v, m, _| { ..m, sent: "pointer ${(v.split_on(" ").last() ?? "")}" }),
			on_with("scroll", |v, m, _| { ..m, sent: "scroll ${v}" }),
		],
		[el("input", [attr("name", name), attr("hidden", "")], []), el("div", [attr("style", "height: 90px")], [])],
	)

rows_of : Model, (Form -> Form) -> Model
rows_of = |m, f| { ..m, forms: m.forms.map(f) }

summary : Model -> Str
summary = |m| "${m.forms.keep_if(|f| f.hot).len().to_str()} hot, ${(m.forms.first() ?? new_form("none")).id}: ${Str.join_with((m.forms.first() ?? new_form("none")).rows, "")}"

button : Str, (Model -> Model) -> View(Model)
button = |id, f| el("button", [attr("id", id), on_click(f)], [text(id)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			button("rows", |m| rows_of(m, |f| { ..f, rows: f.rows.rev() })),
			button("less", |m| rows_of(m, |f| { ..f, rows: f.rows.keep_if(|r| r != "b") })),
			button("more", |m| rows_of(m, |f| { ..f, rows: ["a", "b", "c"] })),
			button("hot", |m| rows_of(m, |f| { ..f, hot: !f.hot })),
			button("order", |m| { ..m, forms: m.forms.rev() }),
			button("leave", |m| { ..m, forms: [], shown: Bool.False }),
			button("back", |m| { ..m, forms: forms_of(m.name), shown: Bool.True }),
			el(
				"button",
				[
					attr("id", "focus"),
					on_click_with(
						|m, ctx| {
							ctx.focus!("#fixed form:has([name=focus])")
							{ ..m, sent: "" }
						},
					),
				],
				[text("focus")],
			),
			el("p", [attr("id", "sent")], [text_of(|m| m.sent)]),
			switch(
				|m| "fixed ${m.name}",
				|key| {
					name = key.drop_prefix("fixed ")
					el(
						"div",
						[],
						[
							el("div", [], if (name == "") [sender("elements"), sender("localName"), box("getBoundingClientRect"), box("scrollTop"), box("clientHeight")] else []),
							el("div", [attr("id", "fixed")], names_of(name).map(fixed)),
						],
					)
				},
			),
			el("div", [attr("id", "forms")], [each(forms_lens, |f| f.id, form)]),
			# The last text of the page: it is written when no write before it failed.
			el("p", [attr("id", "end")], [text_of(summary)]),
		],
	)
