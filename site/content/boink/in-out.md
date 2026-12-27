---
description: "Give an element one animation for when it is mounted and another for when it is removed, with in: and out:."
---

`in:kind` plays when an element is mounted, and `out:kind` plays when it is removed. Use them when the two differ. [`transition:`](/docs/boink/transition) uses one for both. You may also write only one of the two.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { saved : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { saved: Bool.False }
</script>

<main>
	<button onclick={|_| saved = !saved}>Save</button>
	{#if saved}
		<p in:fly={{ y: 20 }} out:fade={{ duration: 800 }}>Saved</p>
	{/if}
</main>
```

The kinds, their options, your own kinds and the modifiers are those of [`transition:`](/docs/boink/transition).

## When they play

`in:` plays when the element's block mounts it, not when the page first shows. While `out:` plays, the element stays on the page, and then it is removed. The leaving element is no longer part of the app, so it takes no clicks.

By default an animation plays only for the element's own block. In this template, closing the panel removes the note at once, unless the note has `|global`:

<!-- with
Model : { panel : Bool, note : Bool }
-->

```boink
{#if panel}
	<section out:fade>
		{#if note}
			<p out:fly|global={{ x: 40 }}>A note</p>
		{/if}
	</section>
{/if}
```

## A list

In an [`{#each}`](/docs/boink/each), each new item plays `in:` and each removed item plays `out:`. For items that only move, add [`animate:`](/docs/boink/animate).

In a lazy list, a row that comes into view by scrolling plays nothing.

## Other platforms

`in:` and `out:` work on the web, Blitz, DVUI, macOS and phones. The kinds differ, as [`transition:`](/docs/boink/transition) describes.
