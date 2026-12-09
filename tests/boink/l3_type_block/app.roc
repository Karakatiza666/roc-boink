app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [el, focus, on_input, scope]
import core.View
import core.Lens
import core.Ctx
import Panel

# Definitions in type blocks (L1b): `Panel.view` in the sibling module Panel.roc, and
# `Header.title_view` in a type block of the app. Each is checked at the place of its use.
Model : { left : Panel.Model, right : Panel.Model, title : Str }

Header :: [].{
	title_view : View(Model)
	title_view = scope("title", el("input", [on_input(|v, m| { ..m, title: v })], []))
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { left: { count: 0, note: "" }, right: { count: 0, note: "" }, title: "" }

left_lens : Lens(Model, Panel.Model)
left_lens = Lens.new(|m| m.left, |m, f| { ..m, left: f(m.left) })

right_lens : Lens(Model, Panel.Model)
right_lens = Lens.new(|m| m.right, |m, f| { ..m, right: f(m.right) })

view : View(Model)
view = el("div", [], [scope("left", focus(left_lens, Panel.view)), scope("right", focus(right_lens, Panel.view)), Header.title_view])
