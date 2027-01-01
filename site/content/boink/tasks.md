---
description: "Tasks in Boink: code that waits and then changes the model, who owns a task, start modes, canceling, errors and running several at once."
---

A **task** is a function that can wait: for a server, for a timer, for a file. You write it from top to bottom, with no callbacks. While it waits, the app keeps running. [Handlers](/docs/boink/handlers) never wait, so they start a task.

## Start a task

```boink Search.boink
<script lang="roc">
import core.Ctx
import core.Http
import core.Io
import core.Writer

Model : { query : Str, hits : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { query: "", hits: "" }

search! : Str, Io({}), Writer(Str) => Try({}, [Canceled])
search! = |q, io, hits| {
	io.sleep!(200)?
	body =
		match Http.get("/search").query("q", q).send!(io, Http.as_text) {
			Ok(text) => text
			Err(Canceled) => return Err(Canceled)
			Err(HttpErr(p)) => Http.message(HttpErr(p))
		}
	hits.write!(|_| body)
	Ok({})
}
</script>

<main>
	<input value={query} oninput={|e, ctx|
		query = e
		ctx.at(hits).latest!("search", |io, w| search!(query, io, w))} />
	<p>{hits}</p>
</main>
```

`ctx.at(hits)` names the only places that the task may change. The task gets two things:

| Value | What it does |
|---|---|
| `io : Io({})` | Waits and effects: HTTP, `io.sleep!`, `io.now!`, child tasks. It cannot read the model |
| A writer | `write!(f)` changes its place and refreshes what reads it. `read!(f)` reads it now |
| `w.when!(f)` | Waits until `f` of the place of writer `w` gives `Ok`. Each write to the model runs `f` again: a write of a handler, a `bind:` or a task |

With one path the task gets the writer. With several, such as `ctx.at(hits, busy)`, it gets a record of writers: `w.hits` and `w.busy`. A task reads other values when it starts, as with `query` in the sample.

A task can also take the whole model: `ctx.run!(save!)`, where `save! : Io(Model) => Try({}, [Canceled])` calls `io.write!(f)` and `io.read!(f)`. Writers are better, because a write through one refreshes less.

`io.sleep!` before the request is a debounce. A new keystroke cancels the task while it sleeps, so no request is sent.

## Start modes

| Call | If a task already runs under `key` | Use for |
|---|---|---|
| `ctx.run!(task!)` | There is no key | Work that may run many times at once |
| `ctx.latest!(key, task!)` | It is canceled and the new one starts | Search as you type, autosave, a restartable timer |
| `ctx.first!(key, task!)` | Nothing starts | A double click on Save |
| `ctx.cancel!(key)` | It is canceled | A Cancel button |

Inside an item of an `{#each}`, each item has its own keys: the key `"save"` in two rows names two tasks. From inside a task, `io.run!`, `io.latest!`, `io.first!` and `io.cancel!` do the same.

## Owners and canceling

Every task has an owner, and ends when its owner is removed. A handler's task is owned by the [block](/docs/boink/effects) of the handler: an `{#if}` branch, an item, a page. When the branch or the item is removed, or the route changes, the task is canceled and its request is aborted.

A canceled task cannot change anything. Its next wait gives `Err(Canceled)`, so `?` leaves the function, and its later writes are dropped. An old answer therefore never replaces a newer one, and you need no request ids. A write of a task can cancel the task itself, when it hides the block that owns it. That write takes effect, so it is safe as the last line of the task.

| Need | Do this |
|---|---|
| Work that must outlive its page, such as a save on leave | `ctx.root().run!(save!)` |
| Undo a "busy" flag however the task ends | `w.busy.write!(\|_\| Bool.True)` then `w.busy.defer!(\|_\| Bool.False)`. With the whole model: `io.defer!(f)` |
| Run a task while a part of the page is shown | [`{#await}`](/docs/boink/await) or [`<boink:effect run>`](/docs/boink/effects) |
| Keep a value from a server and share it | A [load](/docs/boink/loads) |

## Errors

Put an error that the user must see into the model, as in the sample above. A task that ends with an `Err` other than `Canceled` is only reported: on the web in the console and in `app.taskErrors`, on a desktop on standard error. The app continues to run.

## Several at once

On the web, Blitz and DVUI, `pf.Task` runs several waits in one task:

| Call | Result |
|---|---|
| `Task.all!(io, list)` | All results in order. The first error cancels the others |
| `Task.race!(io, list)` | The first one to end. The others are canceled |
| `Task.timeout!(io, ms, child!)` | The result, or `TimedOut` |
| `Task.spawn!(io, child!)` | A future: `await!` it or `cancel!` it |
| `Task.scope!(io, body!)` | At its end, children that still run are canceled |

```roc
import pf.Task

parts = Task.all!(io, [
	|c| Http.get("/a").send!(c, Http.as_text),
	|c| Http.get("/b").send!(c, Http.as_text),
])?
```

`pf.WebSocket` works on the same three platforms. A connection closes when its scope ends.

## Where tasks run

| Platform | Notes |
|---|---|
| Web | Needs JSPI: Chrome and Edge 137, Firefox 153, Safari 27. In an older browser an app with tasks does not start |
| Blitz, DVUI, macOS, Android, iOS | These have no browser, so they have no minimum version. `pf.Task` and `pf.WebSocket` are on Blitz and DVUI only |

A long computation blocks the app, because tasks and the view take turns on one thread. Call `io.yield!()?` from time to time, or move the work to a [worker](/docs/boink/gpu). A worker can give its work [in parts](/docs/macos/workers#streams-and-file-folds).
