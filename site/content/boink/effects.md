---
description: "How long things live in a Boink app: blocks, what mounting starts, what removing stops, and which effect to use."
---

A part of the page that can come and go is a **block**: the app itself, a branch of `{#if}` or `{#match}`, one item of an `{#each}`, the body of `{#key}`, a page. Everything that runs for a part of the page belongs to its block. It starts when the block **mounts** and stops when the block **goes**. You write no cleanup code.

| What makes a block go | Example |
|---|---|
| The condition changes | `{#if open}` becomes false |
| Its key leaves the list | An item is removed. A moved item stays |
| The key of `{#key}` changes | The old body goes and a new one mounts |
| The route changes | A page is left. A layout above it stays |

## What a block owns

| Thing | When the block goes |
|---|---|
| A [task](/docs/boink/tasks) that a handler started | It is canceled, unless `ctx.root()` started it |
| [`<boink:effect>`](/docs/boink/boink-effect) | Its task is canceled and its `defer!` writes apply |
| [`{#await}`](/docs/boink/await) | Its task is canceled and its request aborted |
| [`<boink:every>`](/docs/boink/boink-every), [`<boink:window>`](/docs/boink/boink-window) | The timer or listener is removed |
| [`<boink:title>`](/docs/boink/boink-title) | The title before it shows again |
| A mount of a [load](/docs/boink/loads) | The load goes on and fills the cache |

The model is not part of a block. A value that must go with a part of the page belongs in that item or that page.

## Which one to use

An **effect** keeps something outside the model in step with it. Try the first rows before an effect:

| Need | Use |
|---|---|
| A value that follows from the model | A function in a hole ([Derived values](/docs/boink/derived-values)) |
| An answer to a click or a key | The [handler](/docs/boink/handlers) |
| A value to load and show here | [`{#await}`](/docs/boink/await) |
| A value to load, share and cache | A [load](/docs/boink/loads) |
| A value to keep stored | [`<boink:persist>`](/docs/boink/storage) |
| A socket, a stream, a loop | `<boink:effect run={task}>` |
| Tell the outside about a change: focus, a port, analytics | `<boink:effect do={...}>` |

```boink
<script lang="roc">
import core.Ctx

Model : { editing : Bool, name : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { editing: Bool.False, name: "Ann" }
</script>

<main>
	{#if editing}
		<input id="name" bind:value={name} />
		<boink:effect do={|ctx| ctx.focus!("#name")} />
	{/if}
	<button onclick={|_| editing = !editing}>{if editing "Done" else "Rename"}</button>
</main>
```

The effect runs when the input mounts, so the input has the focus each time it appears. The forms of `run` and `do`, and the key that starts an effect again, are in [`<boink:effect>`](/docs/boink/boink-effect).

A server render runs no effect and no task.
