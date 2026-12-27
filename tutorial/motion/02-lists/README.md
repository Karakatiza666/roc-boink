# 2. Lists

When a list is reordered, its rows jump to their new places and the reader loses them. `animate:flip` makes each row slide there.

```html
	<ul>
		{#each rows as row (row)}
			<li animate:flip={{ duration: 600 }} in:fly={{ x: -100 }} out:fade>
				Row {row}
				<button onclick={|_| rows = rows.keep_if(|r| r != row)}>x</button>
			</li>
		{/each}
	</ul>
```

`in:fly` and `out:fade` are the words of the last lesson. They now play for the row that you add or remove.

`animate:flip` plays when a row that stays moves to another place: after a reorder, a row added above it, or a row removed above it. It needs a keyed `{#each}`, the `(row)` part, and goes on the outer element of the row. The key is how boink knows which row went where. A removed row fades where it is while the others close the gap.

The buttons only write the list. You never say which rows move.

## One after another

Rows that come together also play together. To stagger them, each row needs its own delay, and the options of `in:` and `animate:` are constants. So let CSS do the fade: `transition:css` sets the attribute `data-closed` while a row is hidden, and your stylesheet decides how it gets there. Put this style in `<main>`:

```
<style>li { transition: opacity 0.4s; } li[data-closed] { opacity: 0; }</style>
```

Then replace `in:fly={{ x: -100 }} out:fade` on the row with:

```
transition:css style:transition-delay={"${(row % 3 * 200).to_str()}ms"}
```

and add a button that adds three rows at once:

```
<button onclick={|_| { rows = rows.concat([next, next + 1, next + 2]); next = next + 3 }}>Add three</button>
```

The three rows fade in one after another. The same delay also holds back the fade when such a row is removed.

The full rules are in the [GUIDE, Moves in a list](../../../docs/GUIDE.md#moves-in-a-list-animateflip).

## Try it

- Add rows, then press Reverse.
- Give the move a delay, `animate:flip={{ duration: 600, delay: 300 }}`, and press Reverse again.
- Try the stagger above with "Add three".

Next: [3. Springs](../03-springs)
