# Your first hour

You will build one small app in five steps: a counter, then a todo list, then a reusable component, then data that loads as you type, and last a timer and a save button. Each step is a complete app. Each step adds one or two of the **nine concepts**, and these nine are all you need for a first app:

| # | Concept | In one sentence | Step |
|---|---|---|---|
| 1 | `View` | The view is a value: you build it once, and it shows any model | 1 |
| 2 | holes (`text_of`, `*_of`) | A hole is a function of the model; the host calls it again when the model changes | 1 |
| 3 | handlers (`on_*`) | A handler is a function from the old model to the new one | 1 |
| 4 | `show`, `switch` | Show a part while a condition is true, or pick one part by a key | 1, 2 |
| 5 | `Lens` | Where a part lives in the model: read it, and change it in place | 2 |
| 6 | `each` | A keyed list: each item's view sees only its own item | 2 |
| 7 | `focus` | Mount a view of a part on the part a lens points at | 3 |
| 8 | `View.load`, `Loaded` | Keep the value of a key loaded in a cache in the model; nodes of one key share one load | 4 |
| 9 | `Io` | A task: code that waits in place and writes the model | 5 |

Everything else (`Task.all!`, `when!`, sockets, shared state, hints) is in [COOKBOOK.md](COOKBOOK.md) and [CONCEPTS.md](CONCEPTS.md).

Save each step as `examples/dvui/first.roc` and run it:

```sh
tools/zig/zig build dvui-run -Ddvui -Dapp=examples/dvui/first.roc
```

To only type-check, run `tools/roc/roc check examples/dvui/first.roc`. It takes less than a second.

## Step 1. A counter: `View`, holes, handlers, `show`

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import dvui.Dvui

Model : { count : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Counter"), Dvui.size(320, 200)],
		[
			Dvui.row(
				[Dvui.pad(16), Dvui.gap(8), Dvui.align(Center)],
				[
					Dvui.button([Dvui.on_click(|m| { count: m.count - 1 })], [Dvui.text("-")]),
					Dvui.label([Dvui.font_size(24)], [Dvui.text_of(|m| m.count.to_str())]),
					Dvui.button([Dvui.on_click(|m| { count: m.count + 1 })], [Dvui.text("+")]),
					Dvui.show(|m| m.count < 0, Dvui.text("below zero")),
				],
			),
		],
	)
```

- The app is one value, `main = App.{ init!, view }` (core's `App`, `import core.App`), as on the web and Blitz platforms. The header exposes `Model` and `main`.
- `view` is a value of type `View(Model)`. It is built **once**. Nothing in it runs again except the holes and the handlers. So do not write `if m.count < 0 ... else ...` around widgets: there is no `m` when the view is built.
- `Dvui.text_of(|m| m.count.to_str())` is a **hole**. After every change of the model the host calls the holes that can see the change. If a hole gives new text, the host redraws that one label.
- `Dvui.on_click(|m| { count: m.count + 1 })` is a **handler**: the old model in, the new model out. There is no message type and no `update` function.
- `Dvui.show(cond, part)` mounts `part` while `cond(model)` is true.
- `init!` gets the command-line arguments (one string) and a `Ctx`. Most apps ignore both.
- Layout is CSS flexbox: `Dvui.row` is a flex row, `gap(8)` is `gap: 8px`, `align(Center)` is `align-items: center`, `pad(16)` is `padding: 16px`. Without `align`, a row's or column's children sit at the start of the cross axis (they keep their own height in a row, their own width in a column). See [CONCEPTS.md, "Layout"](CONCEPTS.md#layout).

## Step 2. A todo list: `Lens`, `each`, `switch`

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Lens
import dvui.Dvui

Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { todos: [], draft: "", next: 0 }

## Where the list lives in the model: read it, and change it in place.
todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title == "" {
		m
	} else {
		todo = { id: "t${m.next.to_str()}", title, done: False }
		{ ..m, todos: m.todos.append(todo), draft: "", next: m.next + 1 }
	}
}

## One row. It sees only its own `Todo`: no index, no id in the handlers.
item : View(Todo)
item =
	Dvui.row(
		[Dvui.gap(8), Dvui.align(Center)],
		[
			Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
			Dvui.label([Dvui.width(Fill)], [Dvui.text_of(|t| t.title)]),
			Dvui.button([Dvui.on_click_remove({})], [Dvui.text("x")]),
		],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Todos"), Dvui.size(420, 480)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.text_input([
						Dvui.placeholder("What needs to be done?"),
						Dvui.value_of(|m| m.draft),
						Dvui.on_input(|v, m| { ..m, draft: v }),
						Dvui.on_submit(|_, m| add(m)),
					]),
					Dvui.switch(
						|m| if (m.todos.is_empty()) "empty" else "list",
						|k|
							if k == "empty" {
								Dvui.text("Nothing to do.")
							} else {
								Dvui.each(todos_lens, |t| t.id, item)
							},
					),
					Dvui.text_of(|m| "${m.todos.count_if(|t| !t.done).to_str()} left"),
				],
			),
		],
	)
```

- `todos_lens` says where the list lives: `get` reads it, and the second function changes it in place. Write a lens as `Lens.new(|m| m.field, |m, f| { ..m, field: f(m.field) })`.
- `Dvui.each(lens, key, item)` shows one `item` view for each element of the list. Keys must be unique. They let the host keep, move and remove rows instead of redrawing them.
- `item : View(Todo)`: the row sees only its own `Todo`. Its handler `|b, t| { ..t, done: b }` changes this one todo. It never needs an index or an id. `on_click_remove({})` removes the item from its list.
- `Dvui.switch(key, branch)` mounts the branch for the current key. The host builds each branch once and caches it.
- `Dvui.each` compares items with `==`, so after a write it redraws only the rows that changed. That is why the item type must support `==`, and records of plain data do.
- `Dvui.width(Fill)` on the label is `flex: 1 1 auto`: it takes the row's free space, so the `x` buttons line up at the right edge. In a column, `Fill` on the cross axis stretches a child to the column's width (`align-self: stretch`).

## Step 3. A component: `focus`

The counter of step 1 becomes a component, `counter : View(I64)`. It does not know where its number lives. `Dvui.focus(lens, view)` mounts it on one part of the model:

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Lens
import dvui.Dvui

Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next : U64, goal : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { todos: [], draft: "", next: 0, goal: 3 }

## Where the list lives in the model: read it, and change it in place.
todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title == "" {
		m
	} else {
		todo = { id: "t${m.next.to_str()}", title, done: False }
		{ ..m, todos: m.todos.append(todo), draft: "", next: m.next + 1 }
	}
}

## A component: a view of an `I64`, with no idea where that number lives.
counter : View(I64)
counter =
	Dvui.row(
		[Dvui.gap(8), Dvui.align(Center)],
		[
			Dvui.button([Dvui.on_click(|n| n - 1)], [Dvui.text("-")]),
			Dvui.text_of(|n| n.to_str()),
			Dvui.button([Dvui.on_click(|n| n + 1)], [Dvui.text("+")]),
		],
	)

goal_lens : Lens(Model, I64)
goal_lens = Lens.new(|m| m.goal, |m, f| { ..m, goal: f(m.goal) })

## One row. It sees only its own `Todo`: no index, no id in the handlers.
item : View(Todo)
item =
	Dvui.row(
		[Dvui.gap(8), Dvui.align(Center)],
		[
			Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
			Dvui.label([Dvui.width(Fill)], [Dvui.text_of(|t| t.title)]),
			Dvui.button([Dvui.on_click_remove({})], [Dvui.text("x")]),
		],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Todos"), Dvui.size(420, 480)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.row([Dvui.gap(8), Dvui.align(Center)], [Dvui.text("Daily goal:"), Dvui.focus(goal_lens, counter)]),
					Dvui.text_input([
						Dvui.placeholder("What needs to be done?"),
						Dvui.value_of(|m| m.draft),
						Dvui.on_input(|v, m| { ..m, draft: v }),
						Dvui.on_submit(|_, m| add(m)),
					]),
					Dvui.switch(
						|m| if (m.todos.is_empty()) "empty" else "list",
						|k|
							if k == "empty" {
								Dvui.text("Nothing to do.")
							} else {
								Dvui.each(todos_lens, |t| t.id, item)
							},
					),
					Dvui.text_of(|m| "${m.todos.count_if(|t| !t.done).to_str()} left"),
				],
			),
		],
	)
```

- `counter`'s handlers are `I64 -> I64`. Through `goal_lens` they change `m.goal`, and nothing else.
- Mount the same component twice with two lenses, and it works on two parts. See "Components" in the cookbook for a component with its own state type, and `examples/dvui/pages_l3/` for one in its own module (`Counter.roc`).
- A handler is a plain function, so give a non-trivial one a name and test it with no view: `expect add({ todos: [], draft: "milk", next: 0, goal: 3 }).todos.len() == 1`. `roc test examples/dvui/first.roc` runs the expects.
- `Dvui.focus` redraws the part only when it changed (`==`). For a part without `==` use `Dvui.focus_any`.

## Step 4. Data that loads: `View.load` and `Loaded`

As you type a todo, the app asks a server for hints. The first argument of the app is the server's base URL:

```sh
tools/zig/zig build dvui-run -Ddvui -Dapp=examples/dvui/first.roc -- http://localhost:8080
```

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Lens
import core.Http
import core.Io
import core.Loaded
import core.Remote
import pf.Args
import dvui.Dvui

Todo : { id : Str, title : Str, done : Bool }

HintErr : Http.Error

## The key of one hint list: what the request needs.
Ask : { api : Str, draft : Str }

Model : { api : Str, todos : List(Todo), draft : Str, next : U64, goal : I64, asked : Str, hints : Loaded(Ask, List(Str), HintErr) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| {
	api: Args.first_or(args, "https://hints.example.com"),
	todos: [],
	draft: "",
	next: 0,
	goal: 3,
	asked: "",
	hints: Loaded.empty({ keep: 20, max_age: 60_000 }),
}

hints_lens : Lens(Model, Loaded(Ask, List(Str), HintErr))
hints_lens = Lens.new(|m| m.hints, |m, f| { ..m, hints: f(m.hints) })

## The suggestions for one key. A load gets the key and an `Io({})`: it cannot
## read the model, so what it needs is in the key.
hints! : Ask, Io({}) => Try(List(Str), HintErr)
hints! = |{ api, draft }, io|
	if draft.trim() == "" {
		Ok([])
	} else {
		body = Http.get("${api}/hints").query("q", draft).send!(io, Http.as_text)?
		Ok(body.split_on("\n").drop_if(|l| l == ""))
	}

## The load: the entry of the asked draft, from `hints!`.
hints_of : Model -> Loaded.Load(Ask, List(Str), HintErr)
hints_of = |m| m.hints.entry({ api: m.api, draft: m.asked }).from(hints!)

hint_lines : Remote(List(Str), HintErr) -> List(Str)
hint_lines = |r|
	match r {
		Idle => []
		Loading => ["..."]
		Ready(found) => found
		Failed(err) => ["no hints: ${Str.inspect(err)}"]
	}

## Where the list lives in the model: read it, and change it in place.
todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title == "" {
		m
	} else {
		todo = { id: "t${m.next.to_str()}", title, done: False }
		{ ..m, todos: m.todos.append(todo), draft: "", asked: "", next: m.next + 1 }
	}
}

## A component: a view of an `I64`, with no idea where that number lives.
counter : View(I64)
counter =
	Dvui.row(
		[Dvui.gap(8), Dvui.align(Center)],
		[
			Dvui.button([Dvui.on_click(|n| n - 1)], [Dvui.text("-")]),
			Dvui.text_of(|n| n.to_str()),
			Dvui.button([Dvui.on_click(|n| n + 1)], [Dvui.text("+")]),
		],
	)

goal_lens : Lens(Model, I64)
goal_lens = Lens.new(|m| m.goal, |m, f| { ..m, goal: f(m.goal) })

## One row. It sees only its own `Todo`: no index, no id in the handlers.
item : View(Todo)
item =
	Dvui.row(
		[Dvui.gap(8), Dvui.align(Center)],
		[
			Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
			Dvui.label([Dvui.width(Fill)], [Dvui.text_of(|t| t.title)]),
			Dvui.button([Dvui.on_click_remove({})], [Dvui.text("x")]),
		],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Todos"), Dvui.size(420, 480)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.row([Dvui.gap(8), Dvui.align(Center)], [Dvui.text("Daily goal:"), Dvui.focus(goal_lens, counter)]),
					Dvui.text_input([
						Dvui.placeholder("What needs to be done?"),
						Dvui.value_of(|m| m.draft),
						Dvui.on_input_with(
							|v, m, ctx| {
								ctx.debounce!("hints", 300, |later| { ..later, asked: later.draft })
								{ ..m, draft: v }
							},
						),
						Dvui.on_submit(|_, m| add(m)),
					]),
					View.load(hints_lens, hints_of),
					Dvui.lines(|m| hint_lines(hints_of(m).state())),
					Dvui.switch(
						|m| if (m.todos.is_empty()) "empty" else "list",
						|k|
							if k == "empty" {
								Dvui.text("Nothing to do.")
							} else {
								Dvui.each(todos_lens, |t| t.id, item)
							},
					),
					Dvui.text_of(|m| "${m.todos.count_if(|t| !t.done).to_str()} left"),
				],
			),
		],
	)
```

- `Loaded(k, a, e)` is a cache in the model: one value for each key. `m.hints.at(key)` gives a `Remote(a, e)`: `Ready(a)`, `Failed(e)` or `Loading`, also for a key that is not there yet.
- `View.load(lens, of)` keeps the entry of `of(model)` loaded in the cache behind `lens`. It calls the function that loads when the key is not in the cache, when its last load failed, or when its value is older than `max_age` (ms, from `Loaded.empty`). Here a hint list stays good for one minute: when you type a draft again, its hints show at once and no request goes out.
- The key is `asked`, not `draft`. `ctx.debounce!("hints", 300, ...)` writes `asked` 300 ms after the last key press, and each key press starts the wait again. So the app asks once for each pause, not once for each letter. A load that started still ends and goes into the cache, for when you type that draft again.
- `hints!` is a task body. `?` passes HTTP errors up, and the node writes `Failed(err)` for an error.
- To load a key again before its max age, write `m.hints.invalidate(key)` in a handler. A load that runs again shows the old value until the new value comes (`m.hints.loading(key)` is `True` meanwhile).
- `pf.Args` reads the arguments: `Args.first_or(args, default)`, `Args.flag(args, "port")`.

## Step 5. Tasks: `Io`

```roc
app [Model, main] {
	pf: platform "../../platforms/dvui/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Lens
import core.Codec
import core.Http
import core.Io
import core.Loaded
import core.Remote
import pf.Args
import dvui.Dvui

Todo : { id : Str, title : Str, done : Bool }

HintErr : Http.Error

## The key of one hint list: what the request needs.
Ask : { api : Str, draft : Str }

Model : { api : Str, todos : List(Todo), draft : Str, next : U64, goal : I64, asked : Str, hints : Loaded(Ask, List(Str), HintErr), left : U64, saving : Bool, status : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| {
	api: Args.first_or(args, "https://hints.example.com"),
	todos: [],
	draft: "",
	next: 0,
	goal: 3,
	asked: "",
	hints: Loaded.empty({ keep: 20, max_age: 60_000 }),
	left: 0,
	saving: False,
	status: "",
}

hints_lens : Lens(Model, Loaded(Ask, List(Str), HintErr))
hints_lens = Lens.new(|m| m.hints, |m, f| { ..m, hints: f(m.hints) })

## The suggestions for one key. A load gets the key and an `Io({})`: it cannot
## read the model, so what it needs is in the key.
hints! : Ask, Io({}) => Try(List(Str), HintErr)
hints! = |{ api, draft }, io|
	if draft.trim() == "" {
		Ok([])
	} else {
		body = Http.get("${api}/hints").query("q", draft).send!(io, Http.as_text)?
		Ok(body.split_on("\n").drop_if(|l| l == ""))
	}

## The load: the entry of the asked draft, from `hints!`.
hints_of : Model -> Loaded.Load(Ask, List(Str), HintErr)
hints_of = |m| m.hints.entry({ api: m.api, draft: m.asked }).from(hints!)

## Count down once a second while `left > 0`. When the last write makes
## `left` 0, the `show` around this task hides and the task ends: the
## model says what runs.
tick! : Io(Model) => Try({}, [Canceled])
tick! = |io| {
	while True {
		io.sleep!(1_000)?
		io.write!(|m| { ..m, left: m.left - 1 })
	}
}

## Post the list. The click wrote `saving: True` before this starts; the
## defer clears it however the task ends (done, canceled, crashed).
save! : Io(Model) => Try({}, [Canceled])
save! = |io| {
	io.defer!(|m| { ..m, saving: False })
	(api, todos) = io.read!(|m| (m.api, m.todos))
	body = Str.join_with(todos.map(|t| t.title), "\n")
	status =
		match Http.post("${api}/save").body(Codec.bytes("text/plain"), body.to_utf8()).send!(io, Http.response) {
			Ok(r) if r.status < 300 => "saved"
			Ok(r) => "save failed: HTTP ${r.status.to_str()}"
			Err(Canceled) => return Err(Canceled)
			Err(e) => "save failed: ${Str.inspect(e)}"
		}
	io.write!(|m| { ..m, status })
	Ok({})
}

hint_lines : Remote(List(Str), HintErr) -> List(Str)
hint_lines = |r|
	match r {
		Idle => []
		Loading => ["..."]
		Ready(found) => found
		Failed(err) => ["no hints: ${Str.inspect(err)}"]
	}

## Where the list lives in the model: read it, and change it in place.
todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title == "" {
		m
	} else {
		todo = { id: "t${m.next.to_str()}", title, done: False }
		{ ..m, todos: m.todos.append(todo), draft: "", asked: "", next: m.next + 1 }
	}
}

## A component: a view of an `I64`, with no idea where that number lives.
counter : View(I64)
counter =
	Dvui.row(
		[Dvui.gap(8), Dvui.align(Center)],
		[
			Dvui.button([Dvui.on_click(|n| n - 1)], [Dvui.text("-")]),
			Dvui.text_of(|n| n.to_str()),
			Dvui.button([Dvui.on_click(|n| n + 1)], [Dvui.text("+")]),
		],
	)

goal_lens : Lens(Model, I64)
goal_lens = Lens.new(|m| m.goal, |m, f| { ..m, goal: f(m.goal) })

## One row. It sees only its own `Todo`: no index, no id in the handlers.
item : View(Todo)
item =
	Dvui.row(
		[Dvui.gap(8), Dvui.align(Center)],
		[
			Dvui.checkbox([Dvui.checked_of(|t| t.done), Dvui.on_toggle(|b, t| { ..t, done: b })], []),
			Dvui.label([Dvui.width(Fill)], [Dvui.text_of(|t| t.title)]),
			Dvui.button([Dvui.on_click_remove({})], [Dvui.text("x")]),
		],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Todos"), Dvui.size(420, 480)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.row([Dvui.gap(8), Dvui.align(Center)], [Dvui.text("Daily goal:"), Dvui.focus(goal_lens, counter)]),
					Dvui.text_input([
						Dvui.placeholder("What needs to be done?"),
						Dvui.value_of(|m| m.draft),
						Dvui.on_input_with(
							|v, m, ctx| {
								ctx.debounce!("hints", 300, |later| { ..later, asked: later.draft })
								{ ..m, draft: v }
							},
						),
						Dvui.on_submit(|_, m| add(m)),
					]),
					View.load(hints_lens, hints_of),
					Dvui.lines(|m| hint_lines(hints_of(m).state())),
					Dvui.switch(
						|m| if (m.todos.is_empty()) "empty" else "list",
						|k|
							if k == "empty" {
								Dvui.text("Nothing to do.")
							} else {
								Dvui.each(todos_lens, |t| t.id, item)
							},
					),
					Dvui.text_of(|m| "${m.todos.count_if(|t| !t.done).to_str()} left"),
					Dvui.row(
						[Dvui.gap(8), Dvui.align(Center)],
						[
							Dvui.button([Dvui.on_click(|m| { ..m, left: 25 * 60 })], [Dvui.text("Focus 25 min")]),
							Dvui.button([Dvui.on_click(|m| { ..m, left: 0 })], [Dvui.text("Stop")]),
							Dvui.text_of(|m| if (m.left == 0) "" else "${(m.left // 60).to_str()} min ${(m.left % 60).to_str()} s"),
							Dvui.show(|m| m.left > 0, Dvui.task("timer", tick!)),
						],
					),
					Dvui.row(
						[Dvui.gap(8), Dvui.align(Center)],
						[
							Dvui.button(
								[Dvui.disabled_of(|m| m.saving), Dvui.on_click_run(|m| { ..m, saving: True, status: "saving..." }, save!)],
								[Dvui.text("Save")],
							),
							Dvui.text_of(|m| m.status),
						],
					),
				],
			),
		],
	)
```

Two tasks, two ways to start one:

- **A task node**, `Dvui.task("timer", tick!)`: the task runs while its node is mounted. It sits inside `show(|m| m.left > 0, ...)`, so "Focus 25 min" starts it and "Stop" cancels it, because each is a plain write. When `tick!` itself writes `left: 0`, the `show` hides and the task ends at that write. **The model says what runs.**
- **A task the user starts**, `Dvui.on_click_run(pending, save!)`: the click first writes `pending` (`saving: True`), then `save!` starts and sees that write. The task belongs to the button. If the button goes, the save is canceled.

What a task can do with its `io : Io(Model)`:

| Call | Does | Waits |
|---|---|---|
| `io.read!(\|m\| ...)` | read the model now | no |
| `io.write!(\|m\| ...)` | change the model now; the next frame shows it | no |
| `io.defer!(\|m\| ...)` | change the model when the task ends, however it ends | no |
| `io.sleep!(ms)` | wait | yes |
| `Http.get(url).send!(io, expectation)` | HTTP(S) | yes |
| `io.when!(\|m\| ...)` | wait until a function of the model is `Ok` | yes |
| `io.read_line!()`, `io.print!(text)` | stdin, stdout | `read_line!` waits |

`save!` calls `io.defer!` first. Then `saving` goes back to `False` whether the post succeeds, fails, is canceled or crashes, and the Save button can never stay disabled.

A task's type is `Io(Model) => Try({}, [Canceled])` (or with more error tags). It ends with `Ok({})`. If it returns another `Err`, the host prints the error with the task's name on standard error. Put errors that the user should see into the model, as `save!` does with `status`.

## Where next

- [COOKBOOK.md](COOKBOOK.md): many requests at once, a queue, form checks, WebSockets, a CLI tool, styling, components, shared state, tests.
- [CONCEPTS.md](CONCEPTS.md): who owns a task, what cancels it, which writes are dropped; filtered lists, parent policies, tag-union pages, components.
- [TESTING.md](TESTING.md): test the search of step 4 with virtual time and scripted HTTP answers.
