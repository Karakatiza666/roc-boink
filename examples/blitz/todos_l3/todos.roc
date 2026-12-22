app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, class, el, text, text_of]
import core.View
import core.Ctx
import core.Lens
import html.Anim
import "tw.css" as tw : Str

# The todo list styled with Tailwind v4 on the Blitz platform (milestone M2,
# docs/gpu/blitz-design.md 7.3): the DVUI example (examples/dvui/tailwind_l3/todos.roc) written
# against `packages/html`, the web's frontend, so the same view runs in a browser.
#
# The stylesheet is a `<style>` element in the view with Tailwind's output compiled in
# (`import "tw.css" as tw : Str`; regenerate it with
# `scripts/tailwind.sh -i examples/blitz/todos_l3/todos.css -o examples/blitz/todos_l3/tw.css`). Blitz
# (Stylo) applies it as a browser would. The window is the `boink-window` element: its
# `title`, `width` and `height` are the main window's. The form gives Enter in the field a
# `submit` (Blitz's implicit submission, with our patch 0001 in platforms/blitz/patches).
# The theme follows the system's colour scheme (`prefers-color-scheme` in todos.css); the
# Theme button forces dark. Its label shows the system's scheme from `Html.on_scheme`
# (Q6b, docs/COLOR_SCHEME_DESIGN.md): "Theme: system (light)", or "Theme: dark" when forced.
#
# Edit reports and labels (WRITES W2 and W5, docs/gpu/blitz-design.md 12, "Q9b"): an
# add is an `Html.Edit` `Append` (`Html.on_edit`, reported through `Ctx.edit!`), so the
# host mounts the new item with no keys call for the list; the parts are in label scopes
# and the root handlers name what they write, so a write skips the holes of other
# places. A remove is the item's own (`on_click_remove`, drop self), which needs no
# report. A toggle writes `[].done` (W6's item label, `todos[].done` in the scope): it
# keeps the list, so the host calls no keys hole for it. TestHost and a host without
# read sets ignore both and refresh in full.
#
# Run it: `scripts/blitz.sh run examples/blitz/todos_l3/todos.roc`.
Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next_id : U64, dark : Bool, system_dark : Bool }

main = App.{ init!, view, keep }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| {
	# Each argument is a todo to start with (`todos milk eggs`; the accessibility check).
	titles = args.split_on("\n").keep_if(|t| !t.trim().is_empty())
	todos = titles.map_with_index(|t, i| { id: "t${i.to_str()}", title: t, done: False })
	{ todos, draft: "", next_id: titles.len(), dark: False, system_dark: False }
}

# Dev mode level 3 (docs/DEV-MODEL-KEEP.md): the model kept over a rebuild with the
# compiler's derived JSON codec. The platform reads `keep` only in a dev build: the dev
# host saves the model when `boink dev` ends the app and loads it after `init!` in the
# next build; a production build drops `keep` and its codec. (`boink dev` writes these
# two lines into its build copy of an app that has none.)
keep : Ctx.Keep(Model)
keep = { save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }

view : View(Model)
view =
	el(
		"boink-window",
		[Html.attr_of("title", |m| "Todos (${left(m).to_str()})"), attr("width", "480"), attr("height", "640")],
		[
			el("style", [], [text(tw)]),
			el(
				"div",
				[Html.class_of(|m| if (m.dark) "dark ${column}" else column)],
				[
					el(
						"form",
						[class("flex gap-2"), Html.on_edit(todos_lens, "submit", |_, m| add(m)).writes("=todos draft next_id")],
						[
							Html.scope(
								"draft",
								el(
									"input",
									[
										attr("id", "new"),
										class("flex-1 px-2 py-1 rounded border border-border bg-surface-subtle dark:bg-slate-800"),
										attr("placeholder", "What needs to be done?"),
										Html.prop_of("value", |m| m.draft),
										Html.on_input(|v, m| { ..m, draft: v }),
									],
									[],
								),
							),
							Html.scope(
								"dark system_dark",
								el(
									"button",
									[
										attr("id", "theme"),
										attr("type", "button"),
										class("px-3 py-1 rounded-md bg-primary text-on-primary font-bold shadow-sm hover:bg-primary-hover"),
										Html.on_click(|m| { ..m, dark: !m.dark }),
									],
									[text_of(theme_label)],
								),
							),
							# The system's scheme: once at mount, then on every change.
							Html.scope("system_dark", Html.on_scheme(|scheme, m| { ..m, system_dark: scheme == Dark })),
						],
					),
					el(
						"div",
						[class("flex-1 overflow-auto")],
						[Html.scope("todos", el("div", [attr("id", "list"), class("flex flex-col gap-1")], [Html.each(todos_lens, |t| t.id, item)]))],
					),
					Html.scope("todos", el("span", [attr("id", "left"), class("text-sm text-muted")], [text_of(|m| "${left(m).to_str()} left")])),
				],
			),
		],
	)

column : Str
column = "flex flex-col h-screen p-4 gap-2 bg-surface text-text"

item : View(Todo)
item =
	el(
		"div",
		# FLIP (docs/ANIMATION_DESIGN.md A10): a remove slides the todos after it up to their places.
		[Html.animate(Anim.flip({})), class("group flex items-center gap-2 px-2 py-1 rounded hover:bg-primary-weak dark:hover:bg-slate-700"), Html.attr_of("data-id", |t| t.id)],
		[
			el("input", [attr("type", "checkbox"), class("accent-primary"), Html.attr_of("aria-label", |t| t.title), Html.bool_of("checked", |t| t.done), Html.on("change", |v, t| { ..t, done: v == "true" }).writes("[].done")], []),
			el("span", [Html.class_of(|t| if (t.done) "flex-1 line-through text-muted" else "flex-1 text-text")], [text_of(|t| t.title)]),
			el("button", [attr("type", "button"), class("remove px-2 rounded text-danger opacity-0 group-hover:opacity-100 hover:bg-danger/10"), Html.attr_of("aria-label", |t| "Remove ${t.title}"), Html.on_click_remove({})], [text("x")]),
		],
	)

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

theme_label : Model -> Str
theme_label = |m| if (m.dark) "Theme: dark" else if (m.system_dark) "Theme: system (dark)" else "Theme: system (light)"

left : Model -> U64
left = |m| m.todos.keep_if(|t| !t.done).len()

# The add of the draft as an edit: the new todo to append, and the model with the
# other fields written (the list as it was); a blank draft changes nothing.
add : Model -> Html.Edit(Model, Todo)
add = |m| {
	title = m.draft.trim()
	if title.is_empty() {
		Keep(m)
	} else {
		Append({ ..m, draft: "", next_id: m.next_id + 1 }, [{ id: "t${m.next_id.to_str()}", title, done: False }])
	}
}
