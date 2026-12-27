# 6. Lazy lists

This lesson draws only the visible rows of a long list, with `lazy`. Ten thousand rows are ten thousand elements, and most are out of sight. Write `lazy` and only the rows in view are drawn.

```html
<div id="list" style="height: 240px; overflow-y: auto">
	{#each rows as row (row.id) lazy onrange={|r| shown = r}}
		<p>{row.label}</p>
	{/each}
</div>
```

`lazy` goes after the key. The box around the list needs a height and `overflow-y: auto`. This box is what you scroll. Boink draws the rows you see and a few more on each side. It leaves empty space for the rest, so the scrollbar behaves as if all were there.

`onrange` runs when the rows in view change. It gets a `Lazy.Shown`: `start`, `end` (not included) and `len`, so the page can show where you are. The model needs a field for it:

```html
<script lang="roc">
import core.Ctx
import core.Lazy

Row : { id : U64, label : Str }

Model : { rows : List(Row), shown : Lazy.Shown }
```

A row that is not drawn has no element, so you cannot scroll to it with an anchor link. Ask Boink to scroll instead:

```html
<button onclick={|_, ctx| ctx.scroll_to!("#list", Index(5000), Start)}>Go to row 5000</button>
```

`Index(5000)` is the place in the list, and `Start` puts that row at the top of the box. Use a lazy list when you have about a thousand rows or more. See [GUIDE.md](../../../docs/GUIDE.md#lazy-lists) for more.

## Try it

- Open the developer tools and count the `<p>` elements in the list. Then scroll.
- Delete `lazy onrange={|r| shown = r}` and count again.
- Write `lazy={{ overscan: 20 }}` to draw more rows past the edges.

Next: [7. A view from data](../07-render-data)
