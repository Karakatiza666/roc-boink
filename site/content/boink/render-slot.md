---
description: "Give a component markup to show: slots, snippets at the use, and fallbacks with {#render}."
---

A use of a component can give it markup. The places where the component shows it are **slots**. `{#render name()}` shows an optional slot, with a fallback. A required slot is written [`{@render name()}`](/docs/boink/render-view).

```boink Card.boink
<script lang="roc" component>
Binds : { open : Bool }
Props : { title : Str }
</script>

<section>
	<h2>{#render header()}{:else}{title}{/render}</h2>
	<button onclick={|_| open = !open}>Toggle</button>
	{#if open}{@render children()}{/if}
</section>
```

```boink Page.boink
<script lang="roc">
import core.Ctx
import Card

Model : { open : Bool, count : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.True, count: 0 }
</script>

<main>
	<Card bind:open={open} title="Tasks">
		{#snippet header()}<i>{count} done</i>{/snippet}
		<button onclick={|_| count = count + 1}>Done</button>
	</Card>
</main>
```

The markup between the tags is the slot `children`. A [`{#snippet}`](/docs/boink/snippet) between the tags is the slot of that name.

| In the component | A use |
|---|---|
| `{@render name()}` | Must give the slot |
| `{#render name()}{:else}fallback{/render}` | May give it. Without it, the fallback shows |

Write nothing between `{#render name()}` and `{:else}`.

## Names in the content

Content belongs to the template that writes it. It reads and writes that template's fields, here `count`. It cannot read the component's fields, such as `title`.

## Arguments

A component can pass values to a slot, and the snippet takes them. The item type is in `<script public>`, so that the page can name it:

```boink Items.boink
<script public lang="roc">
Item : { id : U64, name : Str }
</script>

<script lang="roc" component>
Binds : { items : List(Item) }
</script>

<ul>{#each items as it (it.id)}<li>{@render row(it)}</li>{/each}</ul>
```

```boink Shop.boink
<script lang="roc">
import core.Ctx
import Items

Model : { fruit : List(Items.Item) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { fruit: [{ id: 1, name: "Fig" }] }
</script>

<main>
	<Items bind:items={fruit}>
		{#snippet row(item)}<b>{item.name}</b>{/snippet}
	</Items>
</main>
```

Arguments are read-only in the content. To give `children` arguments, write `{#snippet children(x)}`.

A slot can be among the children of an element, or be the whole body of a block. If it is the whole body, its content is one element or block. A component can show a slot several times, and can pass it on: `{@render children()}` inside the content of another component.

## Errors

| Error | Cause |
|---|---|
| `SLOT` | A required slot with no content, a slot that the component does not have, one given twice, the wrong number of parameters, or a slot in an `{#await}` part |
| `RENDER` | `{#render}` with markup before `{:else}`, or with no `{:else}` |
| `WRITE` | A handler writes a slot argument |

Slots work on the web, Blitz, DVUI and macOS.
