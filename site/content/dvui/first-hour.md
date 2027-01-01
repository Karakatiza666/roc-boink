---
description: "Build a small desktop app in five steps: a counter, a todo list, a component, data that loads as you type, and tasks."
---

In five steps you build one small app, and each step is a complete app. First create a project as in [Getting started](/docs/dvui/getting-started):

```sh
boink new first --platform=dvui
cd first
boink dev
```

Replace the content of `src/lib/components/Counter.boink` with the code of each step, and save. Keep the file name, because `app.roc` imports it.

## 1. A counter

```boink Counter.boink
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<window title="Counter" size="320 200">
	<row pad="16" gap="8" align="center">
		<button id="dec" onclick={|_| count = count - 1}>-</button>
		<label font_size="24">{count}</label>
		<button id="inc" onclick={|_| count = count + 1}>+</button>
		{#if count < 0}
			<label>below zero</label>
		{/if}
	</row>
</window>
```

You declare the view once, as markup. `{count}` shows a field of the model, and an event handler such as `count = count + 1` changes it. After the change, Boink updates only the places that read `count`. The part inside `{#if}` is mounted only while the condition is true.

See [the model](/docs/boink/model) and [handlers](/docs/boink/handlers).

## 2. A todo list

```boink Counter.boink
<script lang="roc">
import core.Ctx

Todo : { id : U64, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next : U64 }

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title == "" {
		m
	} else {
		todo = { id: m.next, title, done: False }
		{ ..m, todos: m.todos.append(todo), draft: "", next: m.next + 1 }
	}
}

left : List(Todo) -> U64
left = |todos| todos.count_if(|t| !t.done)

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { todos: [], draft: "", next: 0 }
</script>

<window title="Todos" size="420 480">
	<column pad="16" gap="8">
		<text_input id="new" placeholder="What needs to be done?" bind:value={draft} onsubmit={|_| model = add(model)} />
		{#each todos as todo (todo.id)}
			<row class="todo" gap="8" align="center">
				<checkbox bind:checked={todo.done} />
				<label width="fill">{todo.title}</label>
				<button onclick={|_| drop(todo)}>x</button>
			</row>
		{:else}
			<label>Nothing to do.</label>
		{/each}
		<label>{left(todos)} left</label>
	</column>
</window>
```

- `bind:value={draft}` keeps the text field and `draft` in sync, and `bind:checked` does the same for a checkbox.
- `onsubmit` runs when you press Enter in the text field.
- `{#each}` renders one row per todo, and the key `(todo.id)` identifies each row. Inside the row, `drop(todo)` removes the todo.
- `width="fill"` gives the label the free space of its row, which places the `x` buttons at the right edge.

See [`{#each}`](/docs/boink/each) and [bind:](/docs/boink/bind).

## 3. A component

A component is its own `.boink` file. Create `Stepper.boink` beside `Counter.boink`:

```boink Stepper.boink
<script lang="roc" component>
Binds : { n : I64 }
</script>

<row gap="8" align="center">
	<button onclick={|_| n = n - 1}>-</button>
	<label>{n}</label>
	<button onclick={|_| n = n + 1}>+</button>
</row>
```

`Binds` are the values that the component reads and writes, but that its parent owns. Import the component in `Counter.boink`, add a field `goal`, and use it:

```boink Counter.boink
<script lang="roc">
import core.Ctx
import Stepper

Todo : { id : U64, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next : U64, goal : I64 }

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title == "" {
		m
	} else {
		todo = { id: m.next, title, done: False }
		{ ..m, todos: m.todos.append(todo), draft: "", next: m.next + 1 }
	}
}

left : List(Todo) -> U64
left = |todos| todos.count_if(|t| !t.done)

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { todos: [], draft: "", next: 0, goal: 3 }
</script>

<window title="Todos" size="420 480">
	<column pad="16" gap="8">
		<row gap="8" align="center">
			<label>Daily goal</label>
			<Stepper bind:n={goal} />
		</row>
		<text_input id="new" placeholder="What needs to be done?" bind:value={draft} onsubmit={|_| model = add(model)} />
		{#each todos as todo (todo.id)}
			<row class="todo" gap="8" align="center">
				<checkbox bind:checked={todo.done} />
				<label width="fill">{todo.title}</label>
				<button onclick={|_| drop(todo)}>x</button>
			</row>
		{:else}
			<label>Nothing to do.</label>
		{/each}
		<label>{left(todos)} left</label>
	</column>
</window>
```

The component's buttons change `goal` in your model. See [bindable props](/docs/boink/bindable-props).

## 4. Data that loads

As you type, the app asks a server for hints. `https://hints.example.com` is a placeholder, so without your own server you see the error line.

```boink Counter.boink
<script lang="roc">
import core.Ctx
import core.Http
import core.Io
import Stepper

Todo : { id : U64, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next : U64, goal : I64, asked : Str }

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title == "" {
		m
	} else {
		todo = { id: m.next, title, done: False }
		{ ..m, todos: m.todos.append(todo), draft: "", asked: "", next: m.next + 1 }
	}
}

hints! : Str, Io({}) => Try(Str, Http.Error)
hints! = |draft, io|
	if draft.trim() == "" {
		Ok("")
	} else {
		Http.get("https://hints.example.com/hints").query("q", draft).send!(io, Http.as_text)
	}

left : List(Todo) -> U64
left = |todos| todos.count_if(|t| !t.done)

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { todos: [], draft: "", next: 0, goal: 3, asked: "" }
</script>

<window title="Todos" size="420 480">
	<column pad="16" gap="8">
		<row gap="8" align="center">
			<label>Daily goal</label>
			<Stepper bind:n={goal} />
		</row>
		<text_input id="new" placeholder="What needs to be done?" bind:value={draft} oninput={|e, ctx| ctx.at(asked).debounce!("hints", 300, |_| e)} onsubmit={|_| model = add(model)} />
		{#await |io| hints!(asked, io)}
			<label>...</label>
		{:then found}
			<label wrap="words">{found}</label>
		{:catch err}
			<label>no hints: {Http.message(err)}</label>
		{/await}
		{#each todos as todo (todo.id)}
			<row class="todo" gap="8" align="center">
				<checkbox bind:checked={todo.done} />
				<label width="fill">{todo.title}</label>
				<button onclick={|_| drop(todo)}>x</button>
			</row>
		{:else}
			<label>Nothing to do.</label>
		{/each}
		<label>{left(todos)} left</label>
	</column>
</window>
```

- `{#await}` runs the function and shows one part while it is pending, and another for the result.
- The request depends on `asked`. When `asked` changes, the previous request is canceled and a new one starts, so a stale response never shows.
- `ctx.at(asked).debounce!` writes `asked` 300 ms after the last keystroke, so the app sends one request per pause instead of one per letter.

See [`{#await}`](/docs/boink/await). To cache responses and reuse them, see [loads and the cache](/docs/boink/loads).

## 5. Tasks

Now add a focus timer and a save button.

```boink Counter.boink
<script lang="roc">
import core.Ctx
import core.Http
import core.Io
import core.Writer
import core.Codec
import Stepper

Todo : { id : U64, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, next : U64, goal : I64, asked : Str, left_s : U64, saving : Bool, status : Str }

add : Model -> Model
add = |m| {
	title = m.draft.trim()
	if title == "" {
		m
	} else {
		todo = { id: m.next, title, done: False }
		{ ..m, todos: m.todos.append(todo), draft: "", asked: "", next: m.next + 1 }
	}
}

hints! : Str, Io({}) => Try(Str, Http.Error)
hints! = |draft, io|
	if draft.trim() == "" {
		Ok("")
	} else {
		Http.get("https://hints.example.com/hints").query("q", draft).send!(io, Http.as_text)
	}

tick! : Io({}), Writer(U64) => Try({}, [Canceled])
tick! = |io, seconds| {
	io.sleep!(1_000)?
	seconds.write!(|n| n - 1)
	tick!(io, seconds)
}

save! : Io(Model) => Try({}, [Canceled])
save! = |io| {
	io.defer!(|m| { ..m, saving: False })
	todos = io.read!(|m| m.todos)
	body = Str.join_with(todos.map(|t| t.title), "\n")
	status =
		match Http.post("https://hints.example.com/save").body(Codec.bytes("text/plain"), body.to_utf8()).send!(io, Http.response) {
			Ok(r) if r.status < 300 => "saved"
			Ok(r) => "save failed: HTTP ${r.status.to_str()}"
			Err(Canceled) => return Err(Canceled)
			Err(e) => "save failed: ${Http.message(e)}"
		}
	io.write!(|m| { ..m, status })
	Ok({})
}

left : List(Todo) -> U64
left = |todos| todos.count_if(|t| !t.done)

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { todos: [], draft: "", next: 0, goal: 3, asked: "", left_s: 0, saving: False, status: "" }
</script>

<window title="Todos" size="420 480">
	<column pad="16" gap="8">
		<row gap="8" align="center">
			<label>Daily goal</label>
			<Stepper bind:n={goal} />
		</row>
		<text_input id="new" placeholder="What needs to be done?" bind:value={draft} oninput={|e, ctx| ctx.at(asked).debounce!("hints", 300, |_| e)} onsubmit={|_| model = add(model)} />
		{#await |io| hints!(asked, io)}
			<label>...</label>
		{:then found}
			<label wrap="words">{found}</label>
		{:catch err}
			<label>no hints: {Http.message(err)}</label>
		{/await}
		{#each todos as todo (todo.id)}
			<row class="todo" gap="8" align="center">
				<checkbox bind:checked={todo.done} />
				<label width="fill">{todo.title}</label>
				<button onclick={|_| drop(todo)}>x</button>
			</row>
		{:else}
			<label>Nothing to do.</label>
		{/each}
		<label>{left(todos)} left</label>
		<row gap="8" align="center">
			<button id="focus" onclick={|_| left_s = 25 * 60}>Focus 25 min</button>
			<button id="stop" onclick={|_| left_s = 0}>Stop</button>
			{#if left_s > 0}
				<boink:effect at={left_s} run={tick!} />
				<label>{left_s / 60} min {left_s % 60} s</label>
			{/if}
		</row>
		<row gap="8" align="center">
			<button disabled={saving} onclick={|_, ctx| {
				saving = True
				status = "saving..."
				ctx.run!(save!)
			}}>Save</button>
			<label>{status}</label>
		</row>
	</column>
</window>
```

A **task** is a function that can wait on an async action. This step starts one in two ways:

| Start | The task runs | Example |
|---|---|---|
| `<boink:effect run={...}>` | While its block is mounted | `tick!`: "Focus 25 min" starts it and "Stop" cancels it |
| `ctx.run!(...)` in a handler | While the part of the view that started it is mounted | `save!` |

`tick!` may write only `left_s`, which `at={left_s}` names. `save!` gets `io : Io(Model)` and writes the model with `io.write!`. `io.defer!` runs when the task ends, however it ends, so the button cannot stay disabled.

See [tasks](/docs/boink/tasks), and [files and programs](/docs/dvui/system) for what a task can do on a computer. Then make your app testable with [test scripts](/docs/dvui/testing).
