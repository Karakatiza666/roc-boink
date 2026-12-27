---
description: "ctx is the second parameter of a handler that waits, logs, moves the focus or starts a task."
---

Most handlers only compute the next model. A handler that has to do something else takes a second parameter, the **context**. By custom it is named `ctx`.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { status : Str, shown : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { status: "Ready", shown: 0 }
</script>

<main>
	<p>{status}</p>
	<button onclick={|_, ctx| {
		status = "Working..."
		ctx.after!(1500, |m| { ..m, status: "Done" })
	}}>Start</button>
	<button onclick={|_, ctx| {
		shown = shown + 1
		ctx.log!("shown ${shown.to_str()} times")
	}}>Log</button>
</main>
```

You can choose any name. The handler must have two parameters, the event first and then the context. A function with a name that ends in `!` does something outside the model.

## When a handler needs it

| You want to | Call |
|---|---|
| Change the model later | `ctx.after!(ms, f)` |
| Wait until the user pauses | `ctx.debounce!(key, ms, f)` |
| Get the time | `ctx.now!(f)` |
| Print to the console | `ctx.log!(text)` |
| Move the keyboard focus | `ctx.focus!(selector)` |
| Open or close a `<dialog>` | `ctx.show_modal!(selector)`, `ctx.close_modal!(selector)` |
| Start a task, such as a request | `ctx.run!(task!)`, `ctx.latest!(key, task!)`, `ctx.first!(key, task!)` |
| Cancel a task or a wait | `ctx.cancel!(key)` |

[Context: ctx and tasks](/docs/boink/tasks) explains tasks and the other calls.

## Delayed changes

The `f` that you give to `after!` is a function from a model to a model. It runs later, on the model as it is at that time, not as it was at the click:

<!-- with
Model : { note : Str, saved : U64 }
-->

```boink
<button onclick={|_, ctx| {
	note = "Saved"
	ctx.after!(2000, |m| { ..m, note: "" })
}}>Save</button>
```

In an item of an `{#each}`, `ctx` belongs to the item, and `f` takes the item instead of the model. If the item is removed before then, the write is dropped.

## Where it works

The handlers of a [component](/docs/boink/props) have no `ctx`. Using one there is the error `COMPONENT`. To run something outside the model in a component, use [`<boink:effect>`](/docs/boink/boink-effect).

A handler that reads `ctx` and does not name it as its second parameter is the error `HANDLER PARAMETER`.

Give a handler a `ctx` only when it needs one. A test can run a handler without `ctx` on [`TestHost`](/docs/boink/testing), but not one with it.
