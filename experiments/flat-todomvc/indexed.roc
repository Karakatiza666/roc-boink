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

# Size probe: app.roc with all hole bodies in one `texts` match and all
# handler bodies in one `acts` match, as Elm's `view` and `update`. A hole is
# a closure that holds only its index. Release, speed: 126,753 bytes (app.roc
# 136,453; examples/todomvc_l3 156,934; Joy 86,814). It passes the 15
# TodoMVC browser tests in check mode (docs/BOINK_LAYERS_AND_TEMPLATES.md, 5.4).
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

flag : Bool -> Str
flag = |b| if b "1" else ""

# All holes in one function and all handlers in one function, as Elm's
# `view` and `update`. A hole is an index into the match.
texts : U64, Model, List(U64), U64 -> Str
texts = |i, m, env, d|
	match i {
		0 => m.draft
		1 => flag(!m.todos.is_empty())
		2 => flag(m.todos.all(|t| t.done))
		3 => m.filter
		4 => left(m).to_str()
		5 => if left(m) == 1 " item left" else " items left"
		6 => flag(m.todos.any(|t| t.done))
		7 => if m.filter == "all" "selected" else ""
		8 => if m.filter == "active" "selected" else ""
		9 => if m.filter == "completed" "selected" else ""
		10 => flag(!item(m, env, d).done)
		11 => flag(item(m, env, d).done)
		12 => item_class(item(m, env, d))
		13 => item(m, env, d).title
		14 => flag(item(m, env, d).editing)
		15 => item(m, env, d).draft
		_ => ""
	}

acts : U64, Model, List(U64), U64, Str -> Model
acts = |i, m, env, d, ev|
	match i {
		0 => { ..m, draft: ev }
		1 => add_key(ev, m)
		2 => set_all(ev, m)
		3 => clear_completed(m)
		4 => { ..m, filter: "all" }
		5 => { ..m, filter: "active" }
		6 => { ..m, filter: "completed" }
		7 => over(m, env, d, |t| { ..t, done: ev == "true" })
		8 => over(m, env, d, |t| { ..t, editing: Bool.True, draft: t.title })
		9 => drop(m, env, d)
		10 => over(m, env, d, |t| { ..t, draft: ev })
		11 => over(m, env, d, |t| edit_key(ev, t))
		12 => if ev == "Enter" and item(m, env, d).draft.trim().is_empty() drop(m, env, d) else m
		13 => over(m, env, d, commit)
		_ => m
	}

th : U64 -> (Model, List(U64), U64 -> Str)
th = |i| |m, env, d| texts(i, m, env, d)

hole : U8, Str, U64 -> Attr(Model)
hole = |k, n, i| Hole(k, n, th(i))

on : Str, U8, U64 -> Attr(Model)
on = |e, mo, i| On(e, mo, Pure(|m, env, d, ev| acts(i, m, env, d, ev)))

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
					el("input", [st("class", "new-todo"), st("placeholder", "What needs to be done?"), hole(12, "value", 0), on("input", 2, 0), on("keydown", 4, 1)], []),
				],
			),
			Show(
				th(1),
				el(
					"section",
					[st("class", "main")],
					[
						el("input", [st("id", "toggle-all"), st("class", "toggle-all"), st("type", "checkbox"), hole(13, "checked", 2), on("change", 0, 2)], []),
						el("label", [st("for", "toggle-all")], [tx("Mark all as complete")]),
						el("ul", [st("class", "todo-list")], [Switch(th(3), todo_list)]),
					],
				),
			),
			Show(
				th(1),
				el(
					"footer",
					[st("class", "footer")],
					[
						el("span", [st("class", "todo-count")], [el("strong", [], [TextOf(th(4))]), TextOf(th(5))]),
						el("ul", [st("class", "filters")], [filter_link(7, 4, "#/", "All"), filter_link(8, 5, "#/active", "Active"), filter_link(9, 6, "#/completed", "Completed")]),
						Show(th(6), el("button", [st("class", "clear-completed"), on("click", 4, 3)], [tx("Clear completed")])),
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

item : Model, List(U64), U64 -> Todo
item = |m, env, d| m.todos.get(env.get(d) ?? 0) ?? crash "stale each index"

over : Model, List(U64), U64, (Todo -> Todo) -> Model
over = |m, env, d, f| { ..m, todos: m.todos.update(env.get(d) ?? 0, f) ?? crash "stale each index" }

drop : Model, List(U64), U64 -> Model
drop = |m, env, d| { ..m, todos: m.todos.drop_at(env.get(d) ?? 0) }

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

filter_link : U64, U64, Str, Str -> View(Model)
filter_link = |h, a, href, label| el("li", [], [el("a", [st("href", href), hole(11, "class", h), on("click", 2, a)], [tx(label)])])

todo_list : Str -> View(Model)
todo_list = |filter| {
	row =
		if filter == "active" {
			Show(th(10), todo_item)
		} else if filter == "completed" {
			Show(th(11), todo_item)
		} else {
			todo_item
		}
	Each(|m, _, _| m.todos.map(|t| t.id), row)
}

todo_item : View(Model)
todo_item =
	el(
		"li",
		[hole(11, "class", 12)],
		[
			el(
				"div",
				[st("class", "view")],
				[
					el("input", [st("class", "toggle"), st("type", "checkbox"), hole(13, "checked", 11), on("change", 0, 7)], []),
					el("label", [on("dblclick", 0, 8)], [TextOf(th(13))]),
					el("button", [st("class", "destroy"), on("click", 0, 9)], []),
				],
			),
			Show(th(14), el("input", [st("class", "edit"), hole(12, "value", 15), on("input", 0, 10), on("keydown", 0, 11), on("keydown", 0, 12), on("blur", 0, 13)], [])),
		],
	)
