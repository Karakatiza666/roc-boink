app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Theme
import core.View
import core.Ctx
import core.Lens
import core.Io
import pf.Args
import pf.File
import "tw.css" as tw : Str

# CSS M2 (docs/gpu/styling-css.md 3.1): the todo list styled with Tailwind v4 classes.
#
# `tw.css` is Tailwind's output for `app.css` (which imports Tailwind and the
# Boink preset `packages/dvui/boink.css`, and scans this directory). It is
# compiled into the app, so a release build reads nothing from disk. Regenerate it after a
# class change with `scripts/tailwind.sh -i app.css -o tw.css` (the pinned Tailwind CLI,
# fetched on first use) or `zig build tailwind` (docs/dvui/COOKBOOK.md, "Styling with
# Tailwind"). `todos.html` has the same classes on a web page, for comparison.
#
# Colours come from two places: the theme roles (`bg-surface`, `text-muted`,
# `bg-primary`, `hover:bg-primary-weak`: the preset maps them to the window theme), and
# Tailwind's palette for the dark variant (`dark:bg-slate-800`), which `app.css` turns
# into a class-driven variant: the window carries `dark` while `m.dark` is set.
#
# The dev loop (hot reload, no restart): `todos --live-css=examples/dvui/tailwind_l3/tw.css`
# while `tailwindcss -i app.css -o tw.css --watch` runs. The app follows the file
# (`File.follow_text!`) and shows each new text through `Dvui.stylesheet_of`; the
# model (the todos, the draft) survives. Without the flag it uses the compiled-in copy.
Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next_id : U64, dark : Bool, live_css : Str, css : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { ..init, live_css: Args.flag(args, "live-css") ?? "" }

init : Model
init = { todos: [], draft: "", next_id: 0, dark: False, live_css: "", css: tw }

## The dev loop: the stylesheet from disk, again after every change.
live_css! : Str, Io(Model) => Try({}, [Canceled, WatchErr(File.Err)])
live_css! = |path, io|
	if path == "" {
		Ok({})
	} else {
		File.follow_text!(
			io,
			path,
			|css, c| {
				c.write!(|m| { ..m, css })
				Ok({})
			},
		)
	}

# Labels as in examples/dvui/todos_l3/todos.roc: the window's holes read `todos`, `dark` and `css`.
view : View(Model)
view =
	Dvui.scope(
		"todos dark css",
		Dvui.window(
			[
				Dvui.stylesheet_of(|m| m.css),
				Dvui.class_of(|m| if (m.dark) "dark" else ""),
				Dvui.title_of(|m| "Todos (${left(m).to_str()})"),
				Dvui.size(480, 640),
				Dvui.theme_of(|m| if (m.dark) Theme.dark else Theme.light),
			],
			[
				Dvui.column(
					[Dvui.class("flex flex-col flex-1 p-4 gap-2 bg-surface")],
					[
						Dvui.row(
							[Dvui.class("flex gap-2")],
							[
								Dvui.scope(
									"/draft",
									Dvui.text_input([
										Dvui.id("new"),
										Dvui.class("flex-1 px-2 py-1 rounded border border-border bg-surface-subtle dark:bg-slate-800"),
										Dvui.placeholder("What needs to be done?"),
										Dvui.value_of(|m| m.draft),
										Dvui.on_input(|v, m| { ..m, draft: v }),
										Dvui.on_submit(|_, m| add(m)).keeps_items().writes("/draft /todos /next_id"),
									]),
								),
								Dvui.button(
									[
										Dvui.id("theme"),
										Dvui.class("px-3 py-1 rounded-md bg-primary text-on-primary font-bold shadow-sm hover:bg-primary-hover"),
										Dvui.on_click(|m| { ..m, dark: !m.dark }).writes("dark"),
									],
									[Dvui.text("Theme")],
								),
							],
						),
						Dvui.scroll(
							Vertical,
							[Dvui.class("flex-1")],
							[Dvui.column([Dvui.class("flex flex-col gap-1")], [Dvui.scope("todos", Dvui.each(todos_lens, |t| t.id, item))])],
						),
						Dvui.scope("todos", Dvui.label([Dvui.class("text-sm text-muted")], [Dvui.text_of(|m| "${left(m).to_str()} left")])),
						# The key reads `live_css`; the task writes `css`.
						Dvui.scope("/live_css /css", Dvui.effect(|m| m.live_css, live_css!)),
					],
				),
			],
		),
	)

item : View(Todo)
item =
	Dvui.row(
		[Dvui.class("group flex items-center gap-2 px-2 py-1 rounded hover:bg-primary-weak dark:hover:bg-slate-700")],
		[
			Dvui.checkbox([Dvui.class("accent-primary"), Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
			Dvui.label(
				[Dvui.class_of(|t| if (t.done) "flex-1 line-through text-muted" else "flex-1 text-text"), Dvui.wrap(Words)],
				[Dvui.text_of(|t| t.title)],
			),
			Dvui.button(
				[Dvui.class("px-2 rounded text-danger opacity-0 group-hover:opacity-100 hover:bg-danger/10"), Dvui.on_click_remove({})],
				[Dvui.text("x")],
			),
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
