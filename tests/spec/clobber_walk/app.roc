app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Anim
import html.Html exposing [attr, attr_of, each, el, on_click, text, text_of]
import core.View
import core.Lens
import core.Ctx

# An animated list in a form whose field has the name `parentNode`
# (tests/spec/specs/clobber_walk.scm): the field is that property of its form, and the form is
# the parent of the field, so a walk by the property never ends.
Model : { rows : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { rows: ["a", "b", "c"] }

rows_lens : Lens(Model, List(Str))
rows_lens = Lens.new(|m| m.rows, |m, f| { rows: f(m.rows) })

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "turn"), on_click(|m| { rows: m.rows.rev() })], [text("turn")]),
			el("form", [], [el("input", [attr("name", "parentNode")], []), el("ul", [], [each(rows_lens, |r| r, el("li", [attr_of("class", |r| r), Html.animate(Anim.flip({ duration: 30 }))], [text_of(|r| r)]))])]),
		],
	)
