---
description: "Lay out a DVUI window with rows, columns and grids, which follow the rules of CSS flexbox and grid."
---

DVUI lays a window out with the rules of CSS: flexbox, grid and absolute position. The attributes of the boxes are short names for them.

| Element | As CSS |
|---|---|
| `row` | `display: flex`, side by side |
| `column` | `display: flex`, one below the other |
| `flow` | A row that wraps |
| `grid cols="3"` | A grid with three equal columns |
| `stack` | Its children lie on top of each other |
| `scroll axis="y"` | A box that scrolls its content |

```boink Layout.boink
<script lang="roc">
Model : { open : Bool }

init! = |_args, _ctx| { open: False }
</script>

<window title="Layout" size="480 320">
	<column width="fill" height="fill" min_height="0" pad="16" gap="8">
		<row width="fill" align="center">
			<label width="fill">Inbox</label>
			<button onclick={|_| open = !open}>Filter</button>
		</row>
		{#if open}
			<grid cols="3" gap="8">
				<button>All</button>
				<button>Unread</button>
				<button>Sent</button>
			</grid>
		{/if}
		<scroll axis="y" height="fill" min_height="0">
			<column gap="4">
				<label>First message</label>
				<label>Second message</label>
			</column>
		</scroll>
	</column>
</window>
```

## Space and size

| Attribute | What it does |
|---|---|
| `pad` | Space inside the box: `"8"`, or four numbers |
| `gap` | Space between the children |
| `align` | Place across the box: `start`, `center`, `end`, `stretch` |
| `justify` | Place along the box, for example `between` |
| `align_self` | `align` for one child |
| `equal` | Every child gets the same share |
| `width`, `height` | `Px(n)`, `Pct(n)`, `Fit` or `Fill`. As text, `width="fill"` |
| `min_width`, `max_width`, `min_height`, `max_height` | Limits |

## Who stretches

A `row` or a `column` puts its children at the start of the cross direction. So a button in a row keeps its own height, and a child of a column keeps its own width. A child stretches when you set `width="fill"` in a column or `height="fill"` in a row. The parent can stretch all of them with `align="stretch"`.

Along the main direction, `fill` takes the free space. In the sample, the label pushes the button to the right edge, because the column and the row also have `width="fill"`. Without it a box is as wide as its content, and no space is free.

A box that gets `display: flex` or `grid` from [your CSS](/docs/dvui/styling) follows the CSS defaults instead, so its items stretch, as in a browser.

## Scrolling

A `scroll` needs a size of its own. Give it `height="fill"` in a column, or a number.

A box is normally at least as tall as its content, so a filled `scroll` grows with its rows and does not scroll. Set `min_height="0"` on the `scroll` and on each box around it that has `height="fill"`.

Long lists belong in a [lazy list](/docs/dvui/lazy-lists).

To practice this in a small app, do the lesson [Rows and columns](/tutorial/dvui/layout).
