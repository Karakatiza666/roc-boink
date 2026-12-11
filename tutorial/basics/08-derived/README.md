# 8. Derived values

Some values follow from the model: a total, a count, a label. Do not store them. Compute them.

```html
<script lang="roc">
Model : { items : List(Item) }

total : Model -> U64
total = |m| m.items.fold(0, |sum, it| sum + it.price * it.qty)
</script>

<ul>
	{#each items as it (it.id)}
		{@const line = it.price * it.qty}
		<li>{it.name}: {it.qty} x {it.price} = {line}</li>
	{/each}
</ul>
<p>Total: {total(model)}</p>
```

There are two tools.

A function in the `<script>` is a plain Roc function. `total` takes the model, which you can pass as `model`, and gives a number. Use it in any hole.

`{@const line = ...}` is a name for a value inside a block, such as the body of an `{#each}`. It keeps a hole from repeating a formula.

Boink reads what `total` looks at, so after a click on "+" only the places that depend on `items` run again. A write to some other field would leave `total` alone.

Because the total is computed and never stored, it cannot drift out of date.

## Try it

- Add a `count` function, `m.items.len()`, and show "3 items".
- Show the total with `{#if total(model) > 20}Free delivery!{/if}`.

Next: [9. Match](../09-match)
