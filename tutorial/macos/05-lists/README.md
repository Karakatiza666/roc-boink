# 5. Lists

A `<list>` is a native table. Each child is a `<row>`, and the table makes the views of a row when it first shows the row.

```html
<vstack spacing={8} padding={All(16)} align={Fill} width={AtLeast(320)}>
	<text>{if picked == "" "Pick a city" else "You picked ${picked}"}</text>
	<list opening-height={240} width={Fill} height={Fill}>
		{#each cities as city (city)}
			<row spacing={8} onselect={|_| picked = city}>
				<image symbol="mappin" />
				<text>{city}</text>
			</row>
		{/each}
	</list>
</vstack>
```

A `<list>` scrolls by itself. `opening-height` is its height when the window opens. With `height={Fill}`, it gets taller when the user makes the window taller.

A `<row>` lays out its children side by side, like an `<hstack>`. It sends `select` when the user selects it. The app keeps the selection in the model, here in `picked`.

`{#each}` with a key, `(city)`, is the same as in [Each](../../basics/07-each). `cities` is a constant of the script, so it is not a part of the model.

For thousands of items, add `lazy` to the `{#each}`. Then Boink also builds only the rows in view. See [Lazy lists](../../../site/content/macos/lazy-lists.md).

## Try it

- Add more cities to the script.
- Add `lazy` after `(city)` and run `boink check app.roc`.

Next: [6. Keyboard shortcuts](../06-shortcuts)
