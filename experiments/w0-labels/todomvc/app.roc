app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html
import core.View
import core.Lens
import core.Ctx
import core.Template exposing [Block]

# TodoMVC on the block host. The view is the one in tests/unit/TodoMvc.roc,
# where the test backend checks it, with one change: the checkboxes listen to
# `change` and set the state (the Joy TodoMVC tests send `change`).
Todo : { id : Str, title : Str, done : Bool, editing : Bool, draft : Str }

Model : { todos : List(Todo), draft : Str, filter : Str, next_id : U64 }

main = App.{ init!, view, ops }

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
								Html.on("change", set_all),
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

new_todo : U64, Str -> Todo
new_todo = |id, title| { id: "t${id.to_str()}", title, done: False, editing: False, draft: "" }

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

draft_lens : Lens(Model, Str)
draft_lens = Lens.new(|m| m.draft, |m, f| { ..m, draft: f(m.draft) })

filter_lens : Lens(Model, Str)
filter_lens = Lens.new(|m| m.filter, |m, f| { ..m, filter: f(m.filter) })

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
			Html.el(
				"a",
				[Html.attr("href", href), Html.class_of(|m| if m.filter == key "selected" else ""), Html.on_click_at(filter_lens, |_| key)],
				[Html.text(label)],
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
	Html.each(todos_lens, |t| t.id, item)
}

item_class : Todo -> Str
item_class = |t| Str.join_with([if t.done "completed" else "", if t.editing "editing" else ""].keep_if(|c| !c.is_empty()), " ")

commit : Todo -> Todo
commit = |t| if t.editing { ..t, title: t.draft.trim(), editing: False } else t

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
		[Html.class_of(item_class)],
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

# W0: dump of the op list (root and the switch branches).
dump : Template(Model), Str -> List(Str)
dump = |t, path| {
	ops = Template.ops_of(t)
	ops.map_with_index(|o, i| "${path} ${i.to_str()}: ${o.code.to_str()} n${o.n.to_str()} a=${o.a}")
		.concat(ops.fold([], |acc, o| if o.code == 6 ["all", "active", "completed"].fold(acc, |a2, k| a2.concat(dump(Box.unbox(o.branch)(k), "${path}/${k}"))) else acc))
}

expect {
	lines = dump(Template.lower(view, |_| Ctx.none({})), "")
	dbg Str.join_with(lines, "\n")
	lines.len() > 0
}

# W0 probe: the labels a named-lens view would give, as M4 masks over the root
# fields (todos 1, draft 2, filter 4, next_id 8). Only the switch on the filter
# stays all: its branches read the whole model, so it cannot be under a `focus`.
root_b : Dict(U64, Str)
root_b = Dict.from_list([
	(9, "2"), (10, "2"), (11, "11"), (12, "1"), (19, "1"), (20, "1"), (27, "1"),
	(33, "1"), (34, "1"), (40, "4"), (41, "4"), (46, "4"), (47, "4"), (52, "4"), (53, "4"),
	(55, "1"), (58, "1"),
])

label : Str, U64, Template.Op(Model) -> Str
label = |path, i, o|
	if path == "" {
		root_b.get(i) ?? o.b
	} else if o.code == 4 {
		"1 1"
	} else if o.code == 3 or o.code == 5 or (o.code >= 11 and o.code <= 14) or o.code >= 20 {
		# An item reads and writes only its item: the label of its each.
		"1"
	} else {
		o.b
	}

ops : (Block -> Ctx(Model)) -> Template(Model)
ops = |cx| Template.lower(view, cx).relabel(label)
