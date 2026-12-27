# 2. Lists

`animate:flip` makes the rows of a list slide to their new places when the list is reordered. Without it, the rows jump, and the user loses track of them.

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

`in:fly` and `out:fade` come from the last lesson. Here they play for the row that you add or remove.

`animate:flip` plays when a row that stays moves to another place: after a reorder, a row added above it, or a row removed above it. It needs a keyed `{#each}`, which is the `(row)` part. Put it on the outer element of the row. Boink uses the key to find where each row moved. A removed row fades where it is while the others close the gap.

The buttons only write the list. You never say which rows move.

## One after another

Rows that you add together also play together. To stagger them means to start them one after another. That needs a delay of its own on each row, but the options of `in:` and `animate:` are constants. So let CSS do the fade: `transition:css` sets the attribute `data-closed` while a row is hidden, and your stylesheet decides how the row fades. Put this style in `<main>`:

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

The three rows fade in one after another. The same delay also delays the fade when such a row is removed.

The full rules are in the [GUIDE, Moves in a list](../../../docs/GUIDE.md#moves-in-a-list-animateflip).

## Try it

- Add rows, then press Reverse.
- Give the move a delay, `animate:flip={{ duration: 600, delay: 300 }}`, and press Reverse again.
- Try the stagger above with "Add three".

Next: [3. Springs](../03-springs)
