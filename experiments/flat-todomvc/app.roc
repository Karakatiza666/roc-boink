app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html
import core.View
import core.Attr
import core.Ctx

# Size probe: TodoMVC as a template compiler could emit it. All holes and
# handlers are root-level functions with the env. No Lens, no focus, no lift.
# Release, speed: 136,453 bytes against 156,934 for examples/todomvc_l3
# (docs/BOINK_LAYERS_AND_TEMPLATES.md, 5). It passes the 15 TodoMVC
# browser tests in check mode when built as build/speed/todomvc.wasm.
Todo : { id : Str, title : Str, done : Bool, editing : Bool, draft : Str }

Model : { todos : List(Todo), draft : Str, filter : Str, next_id : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	n = U64.from_str(flags) ?? 0
	todos = List.repeat({}, n).fold([], |acc, _| acc.append(new_todo(acc.len(), "todo ${acc.len().to_str()}")))
	{ todos, draft: "", filter: "all", next_id: n }
}

el : Str, List(Attr(Model)), List(View(Model)) -> View(Model)
el = |t, a, c| Html.el(t, a, c)

tx : Str -> View(Model)
tx = |t| Html.text(t)

st : Str, Str -> Attr(Model)
st = |n, v| Html.attr(n, v)

hole : U8, Str, (Model, List(U64), U64 -> Str) -> Attr(Model)
hole = |k, n, f| Hole(k, n, f)

on : Str, U8, (Model, List(U64), U64, Str -> Model) -> Attr(Model)
on = |e, m, f| On(e, m, Pure(f))

flag : Bool -> Str
flag = |b| if b "1" else ""

view : View(Model)
view =
	el(
		"section",
		[st("class", "todoapp")],
		[
			el(
				"header",
				[st("class", "header")],
				[
					el("h1", [], [tx("todos")]),
					el(
						"input",
						[
							st("class", "new-todo"),
							st("placeholder", "What needs to be done?"),
							hole(12, "value", |m, _, _| m.draft),
							on("input", 2, |m, _, _, v| { ..m, draft: v }),
							on("keydown", 4, |m, _, _, k| add_key(k, m)),
						],
						[],
					),
				],
			),
			Show(
				|m, _, _| flag(!m.todos.is_empty()),
				el(
					"section",
					[st("class", "main")],
					[
						el(
							"input",
							[st("id", "toggle-all"), st("class", "toggle-all"), st("type", "checkbox"), hole(13, "checked", |m, _, _| flag(m.todos.all(|t| t.done))), on("change", 0, |m, _, _, v| set_all(v, m))],
							[],
						),
						el("label", [st("for", "toggle-all")], [tx("Mark all as complete")]),
						el("ul", [st("class", "todo-list")], [Switch(|m, _, _| m.filter, todo_list)]),
					],
				),
			),
			Show(
				|m, _, _| flag(!m.todos.is_empty()),
				el(
					"footer",
					[st("class", "footer")],
					[
						el(
							"span",
							[st("class", "todo-count")],
							[
								el("strong", [], [TextOf(|m, _, _| left(m).to_str())]),
								TextOf(|m, _, _| if left(m) == 1 " item left" else " items left"),
							],
						),
						el(
							"ul",
							[st("class", "filters")],
							[filter_link("all", "#/", "All"), filter_link("active", "#/active", "Active"), filter_link("completed", "#/completed", "Completed")],
						),
						Show(
							|m, _, _| flag(m.todos.any(|t| t.done)),
							el("button", [st("class", "clear-completed"), on("click", 4, |m, _, _, _| clear_completed(m))], [tx("Clear completed")]),
						),
					],
				),
			),
		],
	)

new_todo : U64, Str -> Todo
new_todo = |id, title| { id: "t${id.to_str()}", title, done: Bool.False, editing: Bool.False, draft: "" }

left : Model -> U64
left = |m| m.todos.keep_if(|t| !t.done).len()

add_key : Str, Model -> Model
add_key = |key, m| {
	title = m.draft.trim()
	if key == "Enter" and !title.is_empty() {
		{ ..m, todos: m.todos.append(new_todo(m.next_id, title)), draft: "", next_id: m.next_id + 1 }
	} else {
		m
	}
}

set_all : Str, Model -> Model
set_all = |v, m| { ..m, todos: m.todos.map(|t| { ..t, done: v == "true" }) }

clear_completed : Model -> Model
clear_completed = |m| { ..m, todos: m.todos.keep_if(|t| !t.done) }

filter_link : Str, Str, Str -> View(Model)
filter_link = |key, href, label|
	el(
		"li",
		[],
		[el("a", [st("href", href), hole(11, "class", |m, _, _| if m.filter == key "selected" else ""), on("click", 2, |m, _, _, _| { ..m, filter: key })], [tx(label)])],
	)

# The item at env[d] and a write to it. A generator emits one pair for each `each`.
item : Model, List(U64), U64 -> Todo
item = |m, env, d| m.todos.get(env.get(d) ?? 0) ?? crash "stale each index"

over : Model, List(U64), U64, (Todo -> Todo) -> Model
over = |m, env, d, f| { ..m, todos: m.todos.update(env.get(d) ?? 0, f) ?? crash "stale each index" }

drop : Model, List(U64), U64 -> Model
drop = |m, env, d| { ..m, todos: m.todos.drop_at(env.get(d) ?? 0) }

todo_list : Str -> View(Model)
todo_list = |filter| {
	row =
		if filter == "active" {
			Show(|m, env, d| flag(!item(m, env, d).done), todo_item)
		} else if filter == "completed" {
			Show(|m, env, d| flag(item(m, env, d).done), todo_item)
		} else {
			todo_item
		}
	Each(|m, _, _| m.todos.map(|t| t.id), row)
}

item_class : Todo -> Str
item_class = |t| Str.join_with([if t.done "completed" else "", if t.editing "editing" else ""].keep_if(|c| !c.is_empty()), " ")

commit : Todo -> Todo
commit = |t| if t.editing { ..t, title: t.draft.trim(), editing: Bool.False } else t

edit_key : Str, Todo -> Todo
edit_key = |key, t|
	if key == "Enter" {
		commit(t)
	} else if key == "Escape" {
		{ ..t, editing: Bool.False, draft: t.title }
	} else {
		t
	}

todo_item : View(Model)
todo_item =
	el(
		"li",
		[hole(11, "class", |m, env, d| item_class(item(m, env, d)))],
		[
			el(
				"div",
				[st("class", "view")],
				[
					el(
						"input",
						[st("class", "toggle"), st("type", "checkbox"), hole(13, "checked", |m, env, d| flag(item(m, env, d).done)), on("change", 0, |m, env, d, v| over(m, env, d, |t| { ..t, done: v == "true" }))],
						[],
					),
					el("label", [on("dblclick", 0, |m, env, d, _| over(m, env, d, |t| { ..t, editing: Bool.True, draft: t.title }))], [TextOf(|m, env, d| item(m, env, d).title)]),
					el("button", [st("class", "destroy"), on("click", 0, |m, env, d, _| drop(m, env, d))], []),
				],
			),
			Show(
				|m, env, d| flag(item(m, env, d).editing),
				el(
					"input",
					[
						st("class", "edit"),
						hole(12, "value", |m, env, d| item(m, env, d).draft),
						on("input", 0, |m, env, d, v| over(m, env, d, |t| { ..t, draft: v })),
						on("keydown", 0, |m, env, d, k| over(m, env, d, |t| edit_key(k, t))),
						on("keydown", 0, |m, env, d, k| if k == "Enter" and item(m, env, d).draft.trim().is_empty() drop(m, env, d) else m),
						on("blur", 0, |m, env, d, _| over(m, env, d, commit)),
					],
					[],
				),
			),
		],
	)
