# 5. Long lists

A window with 10,000 widgets is slow. With `lazy`, an [`{#each}`](../../basics/07-each) **mounts** only the rows in view: it makes widgets for those rows and not for the others.

Run it in your project as in [lesson 1](../01-first-window).

```html
<scroll width="fill" height="fill" min_height="0">
	{#each found as r (r.id) lazy onrange={|range| shown = range}}
		<label>{r.name}</label>
	{:else}
		<label>No rows match.</label>
	{/each}
</scroll>
```

A lazy `{#each}` must be in a `<scroll>` that has a height. When the user scrolls, Boink mounts the rows that come into view.

`onrange` runs when the rows in view change. It gets `start`, `end` and `len`, and this app stores them in `shown`, a `Lazy.Shown` from `core.Lazy`. The label `{shown.end - shown.start} rows are in view` uses them. The app hides that label when the list is empty, because `onrange` does not run then.

The filter writes the matching rows to the model:

```html
<text_input value={query} placeholder="Filter" a11y="Filter" width="fill" oninput={|text| {
	query = text
	found = rows.keep_if(|r| r.name.contains(text))
}} />
```

`oninput` runs for each change of the text. Keep the list of a lazy `{#each}` in a field of the model, as `found` here. If the `{#each}` calls a function to filter the list, each row that the window draws calls the function again. With 10,000 rows, a `boink dev` build then takes about 0.4 s to fill the window. A test script also renders every row after each step, so it takes about 20 s for each step.

See [Lazy lists](../../../site/content/dvui/lazy-lists.md) for row heights and options.

## Try it

- Type `999` in the filter. The label shows 19 matching rows.
- Put this button above the `<scroll>`, and add `id="rows"` to the `<scroll>`. The handler takes `ctx`, the [context](../../basics/04-ctx).

```
<button onclick={|_, ctx| ctx.scroll_to!("#rows", Index(5000), Start)}>Go to row 5000</button>
```

Next: [6. Tables](../06-tables)
