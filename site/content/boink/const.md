---
description: "Name a value inside a block of a template with {@const}."
---

`{@const name = expr}` names a value inside a block, so that you write the expression once.

```boink Page.boink
<script lang="roc">
import core.Ctx

Item : { id : U64, name : Str, price : U64, count : U64 }

Model : { items : List(Item) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { items: [{ id: 1, name: "Tea", price: 4, count: 2 }] }
</script>

<ul>
	{#each items as item (item.id)}
		{@const total = item.price * item.count}
		<li class:big={total > 20}>
			{item.name}: {total}
			<button onclick={|_| item.count = item.count + 1}>+</button>
		</li>
	{/each}
</ul>
```

The value follows what it reads, so `total` changes when you add one.

## Where you can write it

You can write it directly in a block:

- the body of `{#if}`, `{:else}`, `{#each}` and `{#key}`
- a part of `{#await}`
- a case of `{#match}`
- a [snippet](/docs/boink/snippet)
- the content that a use gives a [component](/docs/boink/render-slot).

An element is not a block, and neither is the root of the markup: `{@const}` there is the error `CONST PLACE`. For a value of the whole template, write a function in the script and call it, such as `{total(model)}`. See [derived values](/docs/boink/derived-values).

## Rules

The name is read-only, so a handler that writes it is the error `WRITE`. It must be new, not the name of a field or of another name in scope (`NAME CLASH`). The form is one name, with no pattern. `{@const (a, b) = pair}` is the error `CONST`.

`{@const}` works the same on every platform.
