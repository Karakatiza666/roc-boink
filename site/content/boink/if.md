---
description: "Show part of a page only when a condition is true, with {#if}, {:else if} and {:else}."
---

`{#if}` shows its body while a condition is true.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { items : U64, open : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { items: 0, open: Bool.False }
</script>

<main>
	<button onclick={|_| items = items + 1}>Add</button>
	<button onclick={|_| open = !open}>Details</button>

	{#if items == 0}
		<p>The basket is empty.</p>
	{:else if items == 1}
		<p>One item.</p>
	{:else}
		<p>{items} items.</p>
	{/if}

	{#if open and items > 0}
		<input placeholder="Note" />
	{/if}
</main>
```

## The form

| Part | |
|---|---|
| `{#if cond}` | Starts the block. `cond` is a Roc expression that gives a `Bool` |
| `{:else if cond}` | Optional, any number of times |
| `{:else}` | Optional, once, last |
| `{/if}` | Ends the block |

A body can contain text, elements, components and other blocks, and may be empty. The block itself may be the root of the markup. To name a value inside a body, use [`{@const}`](/docs/boink/const).

A condition is a `Bool`, and there is no notion of "truthy", so write `items > 0`, not `items`. To choose by the tag of a union and use its payload, use [`{#match}`](/docs/boink/match).

For one word or number inside a text or an attribute, an expression is enough: `{if open "Hide" else "Show"}`.

## When the branch changes

When a branch is no longer shown, it is removed with its elements. What the browser kept in them, such as the text of an input with no [`bind:`](/docs/boink/bind) or the focus, is lost too. A [task](/docs/boink/await) of the branch is canceled. While the same branch is shown, its elements stay and only the values in them change.

An element can animate when its block is mounted or removed. See [`transition:`](/docs/boink/transition).

## Errors

| Error | Cause |
|---|---|
| `BLOCK MISMATCH` | A part in the wrong place: `{:elif}`, a second `{:else}`, or `{:else}` outside a block |
| `type mismatch` (from Roc) | The condition is not a `Bool` |

The block works the same on every platform.
