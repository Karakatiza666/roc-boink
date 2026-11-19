app [Model, init!, view] {
	pf: platform "../../platforms/desktop/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import dvui.Dvui
import dvui.Style
import dvui.Theme
import core.View
import core.Ctx
import core.Lens

# A todo list: `each` in a virtualized `scroll`, a theme switch between the
# built-in seed themes, a `Style` constant and a status style, and two write
# hints: a quiet input write (`.quiet()`) and an add that keeps the items
# (`.keeps_items()`).
Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next_id : U64, dark : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| init

init : Model
init = { todos: [], draft: "", next_id: 0, dark: Bool.False }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title_of(|m| "Todos (${left(m).to_str()})"), Dvui.size(480, 640), Dvui.theme_of(|m| if (m.dark) Theme.dark else Theme.light)],
		[
			Dvui.column(
				[Dvui.style(page)],
				[
					Dvui.row(
						[Dvui.gap(8)],
						[
							Dvui.text_input([
								Dvui.id("new"),
								Dvui.width(Fill),
								Dvui.placeholder("What needs to be done?"),
								Dvui.value_of(|m| m.draft),
								# Typing changes no list: the list is not compared.
								Dvui.on_input(|v, m| { ..m, draft: v }).quiet(),
								# Adding keeps the other items: only the new one mounts.
								Dvui.on_submit(|_, m| add(m)).keeps_items(),
							]),
							Dvui.button([Dvui.id("theme"), Dvui.on_click(|m| { ..m, dark: !m.dark })], [Dvui.text("Theme")]),
						],
					),
					Dvui.scroll(Vertical, [Dvui.height(Fill)], [Dvui.column([Dvui.gap(4)], [Dvui.each(todos_lens, |t| t.id, item)])]),
					Dvui.label([Dvui.fg(Token(TextMuted))], [Dvui.text_of(|m| "${left(m).to_str()} left")]),
				],
			),
		],
	)

## The page: a constant, shareable between widget kinds.
page : Style
page = Style.new.pad(16).gap(8).bg(Token(Surface))

## A row's look per status: the host shows the hover color (no handler runs).
row_style : Style.Status -> Style
row_style = |st| Style.new.gap(8).align(Center).pad_xy(8, 4).radius(4).bg(if st.hovered Token(PrimaryWeak) else Default)

item : View(Todo)
item =
	Dvui.row(
		[Dvui.class("todo"), Dvui.styled(row_style)],
		[
			Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
			Dvui.label([Dvui.width(Fill), Dvui.wrap(Words)], [Dvui.text_of(|t| t.title)]),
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
		{ ..m, todos: m.todos.append({ id: "t${m.next_id.to_str()}", title, done: Bool.False }), draft: "", next_id: m.next_id + 1 }
	}
}
