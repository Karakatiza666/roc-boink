import html.Html
import core.View
import core.Lens
import core.TestHost

## TodoMVC written with the package. The expects below check the render law
## and the cost of each update with the test backend.
TodoMvc :: [].{
	Todo : { id : Str, title : Str, done : Bool, editing : Bool, draft : Str }

	Model : { todos : List(TodoMvc.Todo), draft : Str, filter : Str, next_id : U64 }

	## A model with `n` open todos.
	init : U64 -> TodoMvc.Model
	init = |n| {
		todos: List.repeat({}, n).fold([], |acc, _| acc.append(new_todo(acc.len(), "todo ${acc.len().to_str()}"))),
		draft: "",
		filter: "all",
		next_id: n,
	}

	view : View(TodoMvc.Model)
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
						Html.el(
							"input",
							[
								Html.class("new-todo"),
								Html.attr("placeholder", "What needs to be done?"),
								Html.prop_of("value", |m| m.draft),
								# Typing changes no list, so the refresh skips the todo items.
								Html.on_input_at(draft_lens, |v, _| v),
								# An add keeps the todos it does not add, so the refresh skips them.
								Html.on_shape("keydown", add_key),
							],
							[],
						),
					],
				),
				Html.show(
					|m| !m.todos.is_empty(),
					Html.el(
						"section",
						[Html.class("main")],
						[
							Html.el(
								"input",
								[
									Html.attr("id", "toggle-all"),
									Html.class("toggle-all"),
									Html.attr("type", "checkbox"),
									Html.bool_of("checked", all_done),
									Html.on_click(toggle_all),
								],
								[],
							),
							Html.el("label", [Html.attr("for", "toggle-all")], [Html.text("Mark all as complete")]),
							Html.el("ul", [Html.class("todo-list")], [Html.switch(|m| m.filter, todo_list)]),
						],
					),
				),
				Html.show(
					|m| !m.todos.is_empty(),
					Html.el(
						"footer",
						[Html.class("footer")],
						[
							Html.el(
								"span",
								[Html.class("todo-count")],
								[
									Html.el("strong", [], [Html.text_of(|m| left(m).to_str())]),
									Html.text_of(|m| if left(m) == 1 " item left" else " items left"),
								],
							),
							Html.el(
								"ul",
								[Html.class("filters")],
								[filter_link("all", "#/", "All"), filter_link("active", "#/active", "Active"), filter_link("completed", "#/completed", "Completed")],
							),
							Html.show(
								|m| m.todos.any(|t| t.done),
								Html.el("button", [Html.class("clear-completed"), Html.on_click_shape(clear_completed)], [Html.text("Clear completed")]),
							),
						],
					),
				),
			],
		)
}

new_todo : U64, Str -> TodoMvc.Todo
new_todo = |id, title| { id: "t${id.to_str()}", title, done: Bool.False, editing: Bool.False, draft: "" }

todos_lens : Lens(TodoMvc.Model, List(TodoMvc.Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

draft_lens : Lens(TodoMvc.Model, Str)
draft_lens = Lens.new(|m| m.draft, |m, f| { ..m, draft: f(m.draft) })

filter_lens : Lens(TodoMvc.Model, Str)
filter_lens = Lens.new(|m| m.filter, |m, f| { ..m, filter: f(m.filter) })

left : TodoMvc.Model -> U64
left = |m| m.todos.keep_if(|t| !t.done).len()

all_done : TodoMvc.Model -> Bool
all_done = |m| m.todos.all(|t| t.done)

add_key : Str, TodoMvc.Model -> TodoMvc.Model
add_key = |key, m| {
	title = m.draft.trim()
	if key == "Enter" and !title.is_empty() {
		{ ..m, todos: m.todos.append(new_todo(m.next_id, title)), draft: "", next_id: m.next_id + 1 }
	} else {
		m
	}
}

toggle_all : TodoMvc.Model -> TodoMvc.Model
toggle_all = |m| {
	done = !all_done(m)
	{ ..m, todos: m.todos.map(|t| { ..t, done }) }
}

clear_completed : TodoMvc.Model -> TodoMvc.Model
clear_completed = |m| { ..m, todos: m.todos.keep_if(|t| !t.done) }

filter_link : Str, Str, Str -> View(TodoMvc.Model)
filter_link = |key, href, label|
	Html.el(
		"li",
		[],
		[
			Html.el(
				"a",
				[Html.attr("href", href), Html.class_of(|m| if m.filter == key "selected" else ""), Html.on_click_at(filter_lens, |_| key)],
				[Html.text(label)],
			),
		],
	)

# The filter is a `switch` key. Each branch has its own item template.
todo_list : Str -> View(TodoMvc.Model)
todo_list = |filter| {
	item =
		if filter == "active" {
			Html.show(|t| !t.done, todo_item)
		} else if filter == "completed" {
			Html.show(|t| t.done, todo_item)
		} else {
			todo_item
		}
	Html.each(todos_lens, |t| t.id, item)
}

item_class : TodoMvc.Todo -> Str
item_class = |t| Str.join_with([if t.done "completed" else "", if t.editing "editing" else ""].keep_if(|c| !c.is_empty()), " ")

commit : TodoMvc.Todo -> TodoMvc.Todo
commit = |t| if t.editing { ..t, title: t.draft.trim(), editing: Bool.False } else t

edit_key : Str, TodoMvc.Todo -> TodoMvc.Todo
edit_key = |key, t|
	if key == "Enter" {
		commit(t)
	} else if key == "Escape" {
		{ ..t, editing: Bool.False, draft: t.title }
	} else {
		t
	}

todo_item : View(TodoMvc.Todo)
todo_item =
	Html.el(
		"li",
		[Html.class_of(item_class)],
		[
			Html.el(
				"div",
				[Html.class("view")],
				[
					Html.el(
						"input",
						[Html.class("toggle"), Html.attr("type", "checkbox"), Html.bool_of("checked", |t| t.done), Html.on_click(|t| { ..t, done: !t.done })],
						[],
					),
					Html.el("label", [Html.on_dblclick(|t| { ..t, editing: Bool.True, draft: t.title })], [Html.text_of(|t| t.title)]),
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
						Html.on_key(edit_key),
						# TodoMVC: an empty title removes the todo.
						Html.remove_if("keydown", |key, t| key == "Enter" and t.draft.trim().is_empty()),
						Html.on_blur(commit),
					],
					[],
				),
			),
		],
	)

# ---- tests ----

# One user action: selector, match number, event, event data.
Action : (Str, U64, Str, Str)

# Run actions in order. True when the render law holds after each one.
lawful_run : TestHost(TodoMvc.Model), List(Action) -> (TestHost(TodoMvc.Model), Bool)
lawful_run = |h, actions|
	actions.fold(
		(h, h.lawful()),
		|(h1, ok), (sel, nth, event, ev)| {
			h2 = h1.fire_on(sel, nth, event, ev)
			(h2, ok and h2.lawful())
		},
	)

start : U64 -> TestHost(TodoMvc.Model)
start = |n| TestHost.start(TodoMvc.view, TodoMvc.init(n))

titles : TestHost(TodoMvc.Model) -> List(Str)
titles = |h| h.model().todos.map(|t| t.title)

# Add, toggle, edit, delete, filter, clear completed, toggle all: the render law holds after each step.
expect {
	(h, ok) = lawful_run(
		start(3),
		[
			(".new-todo", 0, "input", "buy milk"),
			(".new-todo", 0, "keydown", "Enter"),
			(".toggle", 1, "click", ""),
			("li label", 0, "dblclick", ""),
			(".edit", 0, "input", "  renamed "),
			(".edit", 0, "keydown", "Enter"),
			(".destroy", 2, "click", ""),
			(".filters a", 1, "click", ""),
			(".toggle", 0, "click", ""),
			(".filters a", 2, "click", ""),
			(".clear-completed", 0, "click", ""),
			(".filters a", 0, "click", ""),
			("#toggle-all", 0, "click", ""),
		],
	)
	ok and titles(h) == ["buy milk"] and h.model().todos.all(|t| t.done) and h.count("li.completed") == 1
}

# The steps above have the expected effect on the model.
expect {
	(h, _) = lawful_run(start(3), [(".new-todo", 0, "input", "buy milk"), (".new-todo", 0, "keydown", "Enter"), (".toggle", 1, "click", ""), (".destroy", 2, "click", "")])
	titles(h) == ["todo 0", "todo 1", "buy milk"] and h.model().todos.map(|t| t.done) == [Bool.False, Bool.True, Bool.False] and h.count(".todo-list li") == 3
}

# Filters: "active" hides done items, "completed" shows only them.
expect {
	(h1, ok1) = lawful_run(start(4), [(".toggle", 1, "click", ""), (".toggle", 3, "click", ""), (".filters a", 1, "click", "")])
	(h2, ok2) = lawful_run(h1, [(".filters a", 2, "click", "")])
	ok1 and ok2 and h1.count(".todo-list li") == 2 and h2.count(".todo-list li") == 2 and h2.count("li.completed") == 2
}

# Edit: Escape keeps the old title. An empty title removes the todo.
expect {
	(h, ok) = lawful_run(
		start(3),
		[
			("li label", 1, "dblclick", ""),
			(".edit", 0, "input", "x"),
			(".edit", 0, "keydown", "Escape"),
			("li label", 0, "dblclick", ""),
			(".edit", 0, "input", "  "),
			(".edit", 0, "keydown", "Enter"),
		],
	)
	ok and titles(h) == ["todo 1", "todo 2"] and h.count(".edit") == 0
}

# Toggle all, then toggle all again.
expect {
	(h1, ok1) = lawful_run(start(3), [("#toggle-all", 0, "click", "")])
	(h2, ok2) = lawful_run(h1, [("#toggle-all", 0, "click", "")])
	ok1 and ok2 and h1.count("li.completed") == 3 and h2.count("li.completed") == 0
}

# Cost: a toggle calls the 4 holes of that item and the 12 root holes. The other items are not visited.
# Writes: item class, checkbox, count, and the new "Clear completed" button (element and text).
expect {
	small = start(10).fire_on(".toggle", 5, "click", "")
	big = start(100).fire_on(".toggle", 5, "click", "")
	small.evals() == 16 and big.evals() == 16 and big.writes() == 5 and big.lawful()
}

# Cost: typing in an item's edit field calls only that item's 5 holes (the edit field is shown) and the 12 root holes.
expect {
	h = start(100).fire_on("li label", 7, "dblclick", "").fire_on(".edit", 0, "input", "abc")
	h.evals() == 17 and h.writes() == 1 and h.lawful()
}

# Cost: adding an item (`Html.on_shape`) calls the 11 root holes and the keys hole, and mounts one item (4 holes).
# The kept items are not visited. Writes: value (""), count ("101"); new item: li, class, div, input, checked, label, text, button.
expect {
	small = start(10).fire_on(".new-todo", 0, "input", "new").fire_on(".new-todo", 0, "keydown", "Enter")
	big = start(100).fire_on(".new-todo", 0, "input", "new").fire_on(".new-todo", 0, "keydown", "Enter")
	small.evals() == 16 and big.evals() == 16 and big.writes() == 10 and big.lawful() and big.count(".todo-list li") == 101
}

# Cost: a key that is not Enter in the new-todo field changes nothing. 12 calls, no write.
expect {
	h = start(100).fire_on(".new-todo", 0, "keydown", "a")
	h.evals() == 12 and h.writes() == 0 and h.lawful()
}

# Cost: clear completed (`Html.on_click_shape`) removes the done items and does not visit the kept items.
# Writes: 3 removes, the "Clear completed" button goes.
expect {
	h0 = start(100).fire_on(".toggle", 5, "click", "").fire_on(".toggle", 50, "click", "").fire_on(".toggle", 99, "click", "")
	h = h0.fire_on(".clear-completed", 0, "click", "")
	h.evals() == 12 and h.writes() == 4 and h.lawful() and h.count(".todo-list li") == 97
}

# Cost: deleting an item removes one item, with no moves.
expect {
	h = start(100).fire_on(".destroy", 50, "click", "")
	h.writes() == 2 and h.lawful() and h.count(".todo-list li") == 99
}

# Cost: typing in the new-todo field writes through `Html.on_input_at`, so no list changed. The 11 holes
# outside the items are called (value, 2 shows, toggle-all, switch key, count, text, 3 filter
# links, clear-completed show). No keys call, no item. The same for 10 and 100 todos.
expect {
	small = start(10).fire_on(".new-todo", 0, "input", "new")
	big = start(100).fire_on(".new-todo", 0, "input", "new")
	small.evals() == 11 and big.evals() == 11 and big.writes() == 1 and big.lawful()
}

# Cost: a click on the current filter is also a quiet write (`Html.on_click_at`): 11 holes, no DOM write.
expect {
	h = start(100).fire_on(".filters a", 0, "click", "")
	h.evals() == 11 and h.writes() == 0 and h.lawful()
}
