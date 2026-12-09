app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [el, each, focus, on_click, scope, text, text_of]
import core.View
import core.Lens
import core.Ctx

# Lenses that boink check reads (L2): the getter and the modifier name the same field,
# and the field is under the label scope around each use. A nested field, an item
# field, a lens inline in the view, a whole new record as the modifier.
Todo : { id : Str, title : Str, tags : List(Str) }

Theme : { dark : Bool, accent : Str }

Model : { todos : List(Todo), settings : { theme : Theme, lang : Str } }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { todos: [], settings: { theme: { dark: False, accent: "blue" }, lang: "en" } }

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

tags_lens : Lens(Todo, List(Str))
tags_lens = Lens.new(|t| t.tags, |t, f| { ..t, tags: f(t.tags) })

theme_lens : Lens(Model, Theme)
theme_lens = Lens.new(|m| m.settings.theme, |m, f| { ..m, settings: { ..m.settings, theme: f(m.settings.theme) } })

dark_view : View(Theme)
dark_view = el("button", [on_click(|t| { ..t, dark: !t.dark })], [text_of(|t| if t.dark "dark" else "light")])

item : View(Todo)
item = el("li", [], [text_of(|t| t.title), scope("[].tags", each(tags_lens, |s| s, el("b", [], [text_of(|s| s)])))])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			scope("todos", el("ul", [], [each(todos_lens, |t| t.id, item)])),
			scope("settings.theme", focus(theme_lens, dark_view)),
			scope("settings", focus(Lens.new(|m| m.settings, |m, f| { ..m, settings: f(m.settings) }), text("settings"))),
		],
	)
