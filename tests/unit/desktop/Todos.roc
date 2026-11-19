import dvui.Dvui
import core.View
import core.Lens
import core.TestHost

Todos :: [].{
	Todo : { id : Str, title : Str, done : Bool }

	Model : { todos : List(Todos.Todo), draft : Str, next_id : U64, dark : Bool }

	init : Todos.Model
	init = { todos: [], draft: "", next_id: 0, dark: Bool.False }

	view : View(Todos.Model)
	view =
		Dvui.window(
			[Dvui.title_of(|m| "Todos (${left(m).to_str()})"), Dvui.size(480, 640), Dvui.theme_of(|m| if m.dark dark else light)],
			[
				Dvui.column(
					[Dvui.pad(16), Dvui.gap(8), Dvui.bg(Token("surface"))],
					[
						Dvui.row(
							[Dvui.gap(8)],
							[
								Dvui.text_input(
									[
										Dvui.id("new"),
										Dvui.width(Fill),
										Dvui.placeholder("What needs to be done?"),
										Dvui.value_of(|m| m.draft),
										# Typing changes no list: the items do not refresh.
										Dvui.on_input_at(draft_lens, |v, _| v),
										# Adding keeps the other items: only the new one mounts.
										Dvui.on_submit_shape(|_, m| add(m)),
									],
								),
								Dvui.button([Dvui.id("theme"), Dvui.on_click(|m| { ..m, dark: !m.dark })], [Dvui.text("Theme")]),
							],
						),
						Dvui.scroll(Vertical, [Dvui.height(Fill)], [Dvui.column([Dvui.gap(4)], [Dvui.each(todos_lens, |t| t.id, item)])]),
						Dvui.label([Dvui.fg(Token("muted"))], [Dvui.text_of(|m| "${left(m).to_str()} left")]),
					],
				),
			],
		)
}

light : Dvui.Theme
light = [("surface", Rgb(255, 255, 255)), ("text", Rgb(20, 20, 20)), ("muted", Rgb(120, 120, 120)), ("primary", Rgb(40, 100, 220))]

dark : Dvui.Theme
dark = [("surface", Rgb(24, 24, 28)), ("text", Rgb(230, 230, 230)), ("muted", Rgb(140, 140, 140)), ("primary", Rgb(90, 150, 255))]

item : View(Todos.Todo)
item =
	Dvui.row(
		[Dvui.class("todo"), Dvui.gap(8), Dvui.align(Center), Dvui.pad_xy(8, 4), Dvui.radius(4), Dvui.hover(Dvui.bg(Token("primary")))],
		[
			Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
			Dvui.label([Dvui.width(Fill), Dvui.wrap(Words)], [Dvui.text_of(|t| t.title)]),
			Dvui.button([Dvui.class("remove"), Dvui.on_click_remove({})], [Dvui.text("x")]),
		],
	)

todos_lens : Lens(Todos.Model, List(Todos.Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

draft_lens : Lens(Todos.Model, Str)
draft_lens = Lens.new(|m| m.draft, |m, f| { ..m, draft: f(m.draft) })

left : Todos.Model -> U64
left = |m| m.todos.keep_if(|t| !t.done).len()

add : Todos.Model -> Todos.Model
add = |m| {
	title = m.draft.trim()
	if title.is_empty() {
		m
	} else {
		{ ..m, todos: m.todos.append({ id: "t${m.next_id.to_str()}", title, done: Bool.False }), draft: "", next_id: m.next_id + 1 }
	}
}

expect {
	h = TestHost.start(Todos.view, Todos.init)
		.fire_on("text_input#new", 0, "input", "milk")
		.fire_on("text_input#new", 0, "submit", "milk")
		.fire_on("text_input#new", 0, "input", "eggs")
		.fire_on("text_input#new", 0, "submit", "eggs")
		.fire_on("row.todo checkbox", 0, "change", "true")
	h.model().todos.map(|t| (t.title, t.done)) == [("milk", Bool.True), ("eggs", Bool.False)] and h.lawful() and h.count("row.todo") == 2
}

# An item write calls only the holes of that item and the root holes.
expect {
	h = TestHost.start(Todos.view, { ..Todos.init, todos: [{ id: "a", title: "a", done: Bool.False }, { id: "b", title: "b", done: Bool.False }] })
		.fire_on("row.todo checkbox", 1, "change", "true")
	h.lawful() and h.count("row.todo") == 2 and h.model().todos.map(|t| t.done) == [Bool.False, Bool.True]
}

expect {
	h = TestHost.start(Todos.view, { ..Todos.init, todos: [{ id: "a", title: "a", done: Bool.False }] })
		.fire_on("button.remove", 0, "click", "")
	h.lawful() and h.count("row.todo") == 0
}
