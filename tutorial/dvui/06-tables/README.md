# 6. Tables

A `<table>` has columns of one width each. Its `<table_head>` has one `<th>` for each column, and each `<tr>` is a row. A click on a header sends `sort` to the table.

Run it in your project as in [lesson 1](../01-first-window).

```html
<table col_sizes="fit fill fill" onsort={|e| rows = sorted(rows, e)}>
	<table_head>
		<th>Day</th>
		<th>Steps</th>
		<th>Minutes</th>
	</table_head>
```

`col_sizes` gives the width of each column: `fit` is as wide as its widest cell, `fill` shares the space that is left, a number is pixels, and `50%` is a part of the table.

`onsort` gets a `Dvui.SortEvent`: the `column`, from 0, and the `direction`, `Asc` or `Desc`. A second click on the same header turns the direction, and the header shows an arrow. The table does not move the rows. Your handler sorts the list:

```roc
sorted : List(Day), Dvui.SortEvent -> List(Day)
sorted = |rows, e| {
	up = rows.sort_with(|a, b| {
		x = value(a, e.column)
		y = value(b, e.column)
		if x < y Before else if x > y After else Same
	})
	match e.direction {
		Asc => up
		Desc => up.rev()
	}
}
```

The rows are a keyed [`{#each}`](../../basics/07-each) in a `<column>` in a `<scroll>`, so the header stays in view. `min_height="0"` lets the `<scroll>` be smaller than its rows:

```html
<scroll width="fill" height="fill" min_height="0">
	<column>
		{#each rows as d (d.day)}
			<tr>
				<label>{d.day}</label>
				<label>{d.steps}</label>
				<label>{d.minutes}</label>
			</tr>
		{/each}
	</column>
</scroll>
```

## Try it

- Add `resizable=""` to the `<table>`. Drag the border between two headers.
- Add `col_align="end end end"` to the `<table>`.

Next: [7. Keyboard shortcuts](../07-keys)
