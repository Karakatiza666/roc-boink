# 2. Rows and columns

A `<row>` puts its children side by side, and a `<column>` puts them one below the other. You build a window from these two, and you say which child gets the free space.

Run it in your project as in [lesson 1](../01-first-window).

```html
<row width="fill" height="fill" min_height="0">
	<column width="120" pad="8" gap="4">
		<button width="fill" onclick={|_| folder = "Inbox"}>Inbox</button>
		<button width="fill" onclick={|_| folder = "Sent"}>Sent</button>
		<button width="fill" onclick={|_| folder = "Trash"}>Trash</button>
	</column>
	<separator />
	<column width="fill" height="fill" min_height="0" pad="16" gap="8">
```

The sidebar is 120 px wide. The other column has `width="fill"`, so it takes the rest of the row. A `<separator>` draws a line between them.

A child keeps its own size unless you set `width` or `height`. So each button in the sidebar has `width="fill"`, and the row fills the window in both directions.

The right column has a title, a list and two buttons:

```html
<scroll width="fill" height="fill" min_height="0">
	<column gap="8">
		{#each numbers as n (n)}
			<label>{folder} message {n}</label>
		{/each}
	</column>
</scroll>
<row width="fill" gap="8" justify="end">
	<button>Reply</button>
	<button>Archive</button>
</row>
```

A `<scroll>` scrolls content that does not fit. It takes the height that the title and the buttons leave. `justify="end"` moves the buttons to the right end of their row. These two buttons have no handler.

A box is normally at least as tall as its content. `min_height="0"` removes that limit. Set it on the `<scroll>` and on each box around it that has `height="fill"`. Without it, the list pushes the buttons out of the window.

`pad` takes one number for all sides, or four numbers such as `"8 4 8 4"`. For grids and more attributes, see [Layout](../../../site/content/dvui/layout.md).

## Try it

- Change `justify="end"` to `justify="between"`. The two buttons move to the two ends.
- Change `..=20` to `..=5` in the script. All messages fit, and the scroll bar is gone.

Next: [3. Style with CSS](../03-style)
