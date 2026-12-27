---
description: "Slide the items of a keyed list to their new places with animate:flip."
---

`animate:flip` slides each item of a list to its new place when the list changes order.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { rows : List(U64), next : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { rows: [1, 2, 3], next: 4 }
</script>

<main>
	<button onclick={|_| { rows = rows.prepend(next); next = next + 1 }}>Add</button>
	<button onclick={|_| rows = rows.rev()}>Reverse</button>
	<ul>
		{#each rows as row (row)}
			<li animate:flip={{ duration: 600 }} in:fade out:fade>
				Row {row}
				<button onclick={|_| rows = rows.keep_if(|r| r != row)}>x</button>
			</li>
		{/each}
	</ul>
</main>
```

Write `animate:flip` on the root element of an item of a keyed [`{#each}`](/docs/boink/each), which is the one element of the item's body. Anywhere else it is the error `PLACE`. Boink uses the key to find where an item moved.

Only the items whose place changed move. `animate:flip` works well with [`in:` and `out:`](/docs/boink/in-out). On the web, a leaving item frees its place at once, and the others slide to close the gap.

## Options

| Option | Default |
|---|---|
| `duration` | 400 ms |
| `delay` | 0 |
| `easing` | A curve that slows down at the end |

The options are constants, as for [`transition:`](/docs/boink/transition). The one modifier is `|always`: without it, items jump to their places when the user asks for reduced motion.

To write your settings only once, write a function of the script and use its name:

```boink Glide.boink
<script lang="roc">
import core.Ctx
import html.Anim

Model : { rows : List(U64) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { rows: [1, 2, 3] }

glide : {} -> Anim
glide = |{}| Anim.flip({ duration: 300, easing: "ease-in-out" })
</script>

<main>
	<button onclick={|_| rows = rows.rev()}>Reverse</button>
	<ul>{#each rows as row (row)}<li animate:glide>{row}</li>{/each}</ul>
</main>
```

## Other platforms

| Platform | What differs |
|---|---|
| Blitz | As the web |
| [DVUI](/docs/dvui/styling) | A leaving item keeps its place until its `out:` ends, then the others move at once |
| [macOS](/docs/macos/animation) | In a `vstack` or `hstack`. The rows of a `list` animate by themselves |
| [Phones](/docs/mobile/animation) | On Android, in a `column`, `row` or `form`, not on the rows of a `list` |
