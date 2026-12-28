---
description: "Show a long list in a DVUI window: a lazy {#each} in a scroll draws only the rows in view."
---

A list of many thousands of rows is slow when each row is a widget. Add `lazy` to the [`{#each}`](/docs/boink/each), and only the rows in view are mounted.

```boink Lines.boink
<script lang="roc">
import core.Lazy

Line : { id : U64, text : Str }

Model : { lines : List(Line), shown : Lazy.Shown }

line : U64 -> Line
line = |i| { id: i, text: "Line ${i.to_str()}" }

init! = |_args, _ctx| {
	lines: (0.U64..<10000).iter().map(line).collect(),
	shown: { start: 0, end: 0, len: 0, pinned: Err(None) },
}
</script>

<window title="Lines" size="360 480">
	<column pad="8" gap="4">
		<label>From {shown.start} of {shown.len}</label>
		<button onclick={|_, ctx| ctx.scroll_to!("#lines", Index(5000), Start)}>Go to line 5000</button>
		<scroll id="lines" axis="y" height="360">
			{#each lines as l (l.id) lazy onrange={|r| shown = r}}
				<label>{l.text}</label>
			{/each}
		</scroll>
	</column>
</window>
```

## The rules on DVUI

- Put the `{#each}` in a `<scroll>`, or in the only `<column>` or `<row>` of a `<scroll>`. Any other place is the error `LAZY PLACE`.
- Give the `scroll` a height. With `height="fill"`, also set `min_height="0"` on the `scroll` and on each box around it that has `height="fill"`. Without it the `scroll` is as tall as all its rows.
- The host measures the rows that it draws. For the others it uses the mean height, so rows may differ in height.
- The row with the focus stays mounted while it is out of sight.
- A scroll changes nothing in your model. `onrange` reports which rows are in view: `start`, `end` (not included) and `len`.

| Option | Default | Meaning |
|---|---|---|
| `lazy={{ initial: 30 }}` | 50 | Rows that are mounted before the layout is known |
| `lazy={{ overscan: 2 }}` | 4 | Rows past each edge of the view |

`ctx.scroll_to!(selector, target, align)` scrolls from a handler. The target is `Key(k)` or `Index(i)`, and `align` is `Start`, `Center`, `End` or `Nearest`.

A [test without a window](/docs/dvui/testing) has no layout, so it keeps the first `initial` rows.

To practice this in a small app, do the lesson [Long lists](/tutorial/dvui/long-lists).
