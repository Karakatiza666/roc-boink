app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html
import core.View
import core.Lens
import core.Ctx
import html.Anim

# TodoMVC on the block host. The view is the one in tests/unit/TodoMvc.roc,
# where the test backend checks it, with one change: the checkboxes listen to
# `change` and set the state (the Joy TodoMVC tests send `change`). The parts that
# read or write one field are in a label scope (`Html.scope`), and the root handlers
# say what they write (`.writes`), so a host with read sets skips the holes a write
# does not reach (docs/BOINK_WRITES.md 3.1).
Todo : { id : Str, title : Str, done : Bool, editing : Bool, draft : Str }

Model : { todos : List(Todo), draft : Str, filter : Str, next_id : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	# Flags "100" start with 100 todos (for measurements).
	n = U64.from_str(flags) ?? 0
	todos = List.repeat({}, n).fold([], |acc, _| acc.append(new_todo(acc.len(), "todo ${acc.len().to_str()}")))
	{ todos, draft: "", filter: "all", next_id: n }
}

view : View(Model)
view =
	Html.el(
		"section",
		[Html.class("todoapp")],
		[
			Html.el(
				"header",
				[Html.class("header")],
				[
					Html.el("h1", [], [Html.text("todos")]),
					Html.scope(
						"draft",
						Html.el(
							"input",
							[
								Html.class("new-todo"),
								Html.attr("placeholder", "What needs to be done?"),
								Html.prop_of("value", |m| m.draft),
								# Typing writes the scope, `draft`, which no list reads: the refresh skips the todo items.
								Html.on_input(|v, m| { ..m, draft: v }),
								# An add keeps the todos it does not add, so the refresh skips them.
								Html.on_key(|e, m| add_key(e.key, m)).keeps_items().writes("draft /todos /next_id"),
							],
							[],
						),
					),
				],
			),
			# The section reads the todos; its parts that read the filter say so (`/filter`, a path from the root).
			Html.scope(
				"todos",
				Html.show(
					|m| !m.todos.is_empty(),
					Html.el(
						"section",
						[Html.class("main")],
						[
							Html.scope(
								"todos",
								Html.el(
									"input",
									[
										Html.attr("id", "toggle-all"),
										Html.class("toggle-all"),
										Html.attr("type", "checkbox"),
										Html.bool_of("checked", all_done),
										Html.on("change", set_all),
									],
									[],
								),
							),
							Html.el("label", [Html.attr("for", "toggle-all")], [Html.text("Mark all as complete")]),
							Html.el("ul", [Html.class("todo-list")], [Html.scope("/filter", Html.switch(|m| m.filter, todo_list))]),
						],
					),
				),
			),
			# The section reads the todos; its parts that read the filter say so (`/filter`, a path from the root).
			Html.scope(
				"todos",
				Html.show(
					|m| !m.todos.is_empty(),
					Html.el(
						"footer",
						[Html.class("footer")],
						[
							# `left` runs when the todos change; the count holes read only its value,
							# so a write that keeps the count calls neither.
							Html.scope(
								"todos",
								Html.computed(
									left,
									|n|
										Html.el(
											"span",
											[Html.class("todo-count")],
											[
												Html.el("strong", [], [Html.text_of(|_| n.to_str())]),
												Html.text_of(|_| if (n == 1) " item left" else " items left"),
											],
										),
								),
							),
							Html.el(
								"ul",
								[Html.class("filters")],
								[filter_link("all", "#/", "All"), filter_link("active", "#/active", "Active"), filter_link("completed", "#/completed", "Completed")],
							),
							Html.scope(
								"todos",
								Html.show(
									|m| m.todos.any(|t| t.done),
									Html.el("button", [Html.class("clear-completed"), Html.on_click_shape(clear_completed)], [Html.text("Clear completed")]),
								),
							),
						],
					),
				),
			),
		],
	)

new_todo : U64, Str -> Todo
new_todo = |id, title| { id: "t${id.to_str()}", title, done: False, editing: False, draft: "" }

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

left : Model -> U64
left = |m| m.todos.keep_if(|t| !t.done).len()

all_done : Model -> Bool
all_done = |m| m.todos.all(|t| t.done)

add_key : Str, Model -> Model
add_key = |key, m| {
	title = m.draft.trim()
	if key == "Enter" and !title.is_empty() {
		{ ..m, todos: m.todos.append(new_todo(m.next_id, title)), draft: "", next_id: m.next_id + 1 }
	} else {
		m
	}
}

# A checkbox `change` gives "true" or "false".
set_all : Str, Model -> Model
set_all = |v, m| { ..m, todos: m.todos.map(|t| { ..t, done: v == "true" }) }

clear_completed : Model -> Model
clear_completed = |m| { ..m, todos: m.todos.keep_if(|t| !t.done) }

filter_link : Str, Str, Str -> View(Model)
filter_link = |key, href, label|
	Html.el(
		"li",
		[],
		[
			Html.scope(
				"/filter",
				Html.el(
					"a",
					[Html.attr("href", href), Html.class_of(|m| if (m.filter == key) "selected" else ""), Html.on_click(|m| { ..m, filter: key })],
					[Html.text(label)],
				),
			),
		],
	)

# The filter is a `switch` key. Each branch has its own item template.
todo_list : Str -> View(Model)
todo_list = |filter| {
	item =
		if filter == "active" {
			Html.show(|t| !t.done, todo_item)
		} else if filter == "completed" {
			Html.show(|t| t.done, todo_item)
		} else {
			todo_item
		}
	Html.scope("/todos", Html.each(todos_lens, |t| t.id, item))
}

item_class : Todo -> Str
item_class = |t| Str.join_with([if (t.done) "completed" else "", if (t.editing) "editing" else ""].keep_if(|c| !c.is_empty()), " ")

commit : Todo -> Todo
commit = |t| if (t.editing) { ..t, title: t.draft.trim(), editing: False } else t

edit_key : Str, Todo -> Todo
edit_key = |key, t|
	if key == "Enter" {
		commit(t)
	} else if key == "Escape" {
		{ ..t, editing: False, draft: t.title }
	} else {
		t
	}

todo_item : View(Todo)
todo_item =
	Html.el(
		"li",
		# FLIP (docs/ANIMATION_DESIGN.md A10): a remove or a filter slides the other todos to their places.
		[Html.animate(Anim.flip({})), Html.class_of(item_class)],
		[
			Html.el(
				"div",
				[Html.class("view")],
				[
					Html.el(
						"input",
						[Html.class("toggle"), Html.attr("type", "checkbox"), Html.bool_of("checked", |t| t.done), Html.on("change", |v, t| { ..t, done: v == "true" })],
						[],
					),
					Html.el("label", [Html.on_dblclick(|t| { ..t, editing: True, draft: t.title })], [Html.text_of(|t| t.title)]),
					Html.el("button", [Html.class("destroy"), Html.on_click_remove({})], []),
				],
			),
			Html.show(
				|t| t.editing,
				Html.el(
					"input",
					[
						Html.class("edit"),
						Html.prop_of("value", |t| t.draft),
						Html.on_input(|v, t| { ..t, draft: v }),
						Html.on_key(|e, t| edit_key(e.key, t)),
						# TodoMVC: an empty title removes the todo.
						Html.drop_if_key(|e, t| e.key == "Enter" and t.draft.trim().is_empty()),
						Html.on_blur(commit),
					],
					[],
				),
			),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
