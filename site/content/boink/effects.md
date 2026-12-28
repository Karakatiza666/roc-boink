---
description: "How long each part of a Boink app exists: blocks, what mounting starts, what removing stops, and which effect to use."
---

A **block** is a part of the page that can be mounted and removed: the app itself, a branch of `{#if}` or `{#match}`, one item of an `{#each}`, the body of `{#key}`, a page. Everything that runs for a part of the page belongs to its block. It starts when the block **mounts** and stops when the block is **removed**. You write no cleanup code.

| What removes a block | Example |
|---|---|
| The condition changes | `{#if open}` becomes false |
| Its key leaves the list | An item is removed. A moved item stays |
| The key of `{#key}` changes | The old body is removed and a new one is mounted |
| The route changes | A page is left. A layout above it stays |

## What a block owns

| Thing | When the block is removed |
|---|---|
| A [task](/docs/boink/tasks) that a handler started | It is canceled, unless `ctx.root()` started it |
| [`<boink:effect>`](/docs/boink/boink-effect) | Its task is canceled and its `defer!` writes apply |
| [`{#await}`](/docs/boink/await) | Its task is canceled and its request aborted |
| [`<boink:every>`](/docs/boink/boink-every), [`<boink:window>`](/docs/boink/boink-window) | The timer or listener is removed. macOS and phones have no `<boink:window>` |
| [`<boink:title>`](/docs/boink/boink-title) | The previous title shows again |
| A mount of a [load](/docs/boink/loads) | The load continues and fills the cache |

The model is not part of a block. A value that must be removed with a part of the page belongs in that item or that page.

## Which one to use

An **effect** keeps something outside the model synchronized with the model. Before you use an effect, try the first rows of this table:

| Need | Use |
|---|---|
| A value that follows from the model | A function in a hole ([Derived values](/docs/boink/derived-values)) |
| An answer to a click or a key | The [handler](/docs/boink/handlers) |
| A value to load and show here | [`{#await}`](/docs/boink/await) |
| A value to load, share and cache | A [load](/docs/boink/loads) |
| A value to keep stored | [`<boink:persist>`](/docs/boink/storage) |
| A socket, a stream, a loop | `<boink:effect run={task}>` |
| Report a change to something outside the model: focus, a port, analytics | `<boink:effect do={...}>` |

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
