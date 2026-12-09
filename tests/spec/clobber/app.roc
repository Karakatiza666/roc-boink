app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, el, on_click, text, text_of]
import core.View
import core.Ctx

# Form fields whose names are those of properties (tests/spec/specs/clobber.scm): a field is a
# property of its form, in front of the form's own (the form element's named properties).
Model : U64

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| 0

names : List(Str)
names = ["__boink", "__boinkLeaving", "parentNode", "assignedSlot", "host", "addEventListener", "getRootNode"]

# The title of a form is for the law only (expect-law reads a form that has such a field).
# The button of a form is clicked through its label: the spec runner's own click walks the
# parents by name too.
form : Str -> View(Model)
form = |name| el("form", if (name == "__boinkLeaving") [attr_of("title", |m| m.to_str())] else [], [el("input", [attr("name", name)], []), el("button", [attr("type", "button"), attr("id", "b-${name}"), on_click(|m| m + 1)], [text(name)])])

label : Str -> View(Model)
label = |name| el("label", [attr("for", "b-${name}"), attr("id", "l-${name}")], [text("click ${name}")])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("p", [attr("id", "n")], [text_of(|m| m.to_str())]),
			el("div", [], names.map(label)),
			el("div", [on_click(|m| m + 10)], names.map(form)),
		],
	)
