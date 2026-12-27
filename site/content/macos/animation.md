---
description: "Animate macOS apps with transition:, in:, out:, animate:flip and play:, played by Core Animation."
---

The directives are those of the web: [`transition:`](/docs/boink/transition), [`in:` and `out:`](/docs/boink/in-out) and [`animate:flip`](/docs/boink/animate). On macOS, Core Animation plays them, with the kinds of `MacAnim`.

```boink Motion.boink
<script lang="roc">
Model : { open : Bool, busy : Bool, items : List(Str) }

init! = |_args, _ctx| { open: False, busy: True, items: ["a", "b", "c"] }
</script>

<vstack spacing={8} padding={All(16)}>
	<button onclick={|_| open = !open}>Toggle</button>
	{#if open}
		<text transition:fly={{ y: 20, timing: Spring({ damping: 15 }) }}>Card</text>
	{/if}
	{#if busy}
		<text play:fade|forever|alternate={{ duration: 800 }}>Loading</text>
	{/if}
	<button onclick={|_| items = items.rev()}>Reverse</button>
	{#each items as t (t)}
		<text animate:flip={{ duration: 200 }}>{t}</text>
	{/each}
</vstack>
```

## Kinds

| Kind | What it does |
|---|---|
| `fade`, `fly`, `scale` | Opacity, offset, size |
| `slide` | Scales the layer on one axis. The layout keeps the place |
| `custom` | Your own frames |
| `disclose` | A child of a `vstack` or `hstack` opens its place, and the others move |
| `swap` | On a stack: the branches of an `{#if}` change as one transition |
| `row_fade`, `row_slide`, `row_gap` | The rows of a `list`, with the animations of the table. `row_gap` is for `in:` only |
| `flip` | Items of an `{#each}` move to their new places, not in a `list` |

`fly`, `scale` and `slide` take `timing: Spring({ mass, stiffness, damping })` in place of a duration.

`css`, `blur`, `draw` and `crossfade` do not exist on macOS, and the compiler says what to use.

## Loops

`play:` runs while the element is there, with `|forever` and `|alternate`. Core Animation repeats it, so the app does no work for each frame. For a busy mark, `<progress indeterminate>` has the look of the system.

## Reduced motion

When the system setting "Reduce motion" is on, the plays do not run, and the table and swap kinds that move become fades. `|always` plays them anyway. [`<boink:media>`](/docs/boink/boink-media) tells your app the setting.
