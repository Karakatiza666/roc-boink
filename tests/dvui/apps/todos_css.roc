app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Theme
import core.View
import core.Ctx
import core.Lens

# CSS M1 (docs/gpu/styling-css.md): examples/dvui/todos_l3/todos.roc with its look written as
# CSS, a small stylesheet plus inline `Dvui.style("...")`, instead of typed props. The
# same view, so the same nodes: tests/dvui/scripts/todos-look.scm checks that both
# give the same goldens byte for byte.
Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next_id : U64, dark : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| init

init : Model
init = { todos: [], draft: "", next_id: 0, dark: False }

## The sheet: classes for the bar, the list and the rows; theme roles are custom
## properties (`--boink-*`), so the theme switch needs no restyle.
sheet : Str
sheet =
	\\.bar { display: flex; gap: 8px; align-items: flex-start }
	\\.bar > text_input { flex: 1 }
	\\scroll { flex: 1 }
	\\.list { gap: 4px }
	\\.todo { gap: 8px; align-items: center; padding: 4px 8px; border-radius: 4px }
	\\.todo:hover { background: var(--boink-primary-weak) }
	\\.todo > label { flex: 1; white-space: normal }
	\\.footer { color: var(--boink-text-muted) }

# Labels as in examples/dvui/todos_l3/todos.roc: the window's holes read `todos` and `dark`.
view : View(Model)
view =
	Dvui.scope(
		"todos dark",
		Dvui.window(
			[Dvui.stylesheet(sheet), Dvui.title_of(|m| "Todos (${left(m).to_str()})"), Dvui.size(480, 640), Dvui.theme_of(|m| if (m.dark) Theme.dark else Theme.light)],
			[
				Dvui.column(
					[Dvui.style("padding: 16px; gap: 8px; background: var(--boink-surface)")],
					[
						Dvui.row(
							[Dvui.class("bar")],
							[
								Dvui.scope(
									"/draft",
									Dvui.text_input([
										Dvui.id("new"),
										Dvui.placeholder("What needs to be done?"),
										Dvui.value_of(|m| m.draft),
										Dvui.on_input(|v, m| { ..m, draft: v }),
										Dvui.on_submit(|_, m| add(m)).keeps_items().writes("/draft /todos /next_id"),
									]),
								),
								Dvui.button([Dvui.id("theme"), Dvui.on_click(|m| { ..m, dark: !m.dark }).writes("dark")], [Dvui.text("Theme")]),
							],
						),
						Dvui.scroll(Vertical, [], [Dvui.column([Dvui.class("list")], [Dvui.scope("todos", Dvui.each(todos_lens, |t| t.id, item))])]),
						Dvui.scope("todos", Dvui.label([Dvui.class("footer")], [Dvui.text_of(|m| "${left(m).to_str()} left")])),
					],
				),
			],
		),
	)

item : View(Todo)
item =
	Dvui.row(
		[Dvui.class("todo")],
		[
			Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
			Dvui.label([], [Dvui.text_of(|t| t.title)]),
			Dvui.button([Dvui.class("remove"), Dvui.on_click_remove({})], [Dvui.text("x")]),
		],
	)

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

left : Model -> U64
left = |m| m.todos.keep_if(|t| !t.done).len()

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title.is_empty() {
		m
	} else {
		{ ..m, todos: m.todos.append({ id: "t${m.next_id.to_str()}", title, done: False }), draft: "", next_id: m.next_id + 1 }
	}
}
