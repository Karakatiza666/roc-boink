# 8. Derived values

Do not store a value that follows from the model, such as a total, a count or a label. Compute it.

```html
<script lang="roc">
import core.Ctx

Item : { id : U64, name : Str, price : U64, qty : U64 }

Model : { items : List(Item) }

total : Model -> U64
total = |m| m.items.fold(0, |sum, it| sum + it.price * it.qty)

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	items: [
		{ id: 1, name: "Tea", price: 3, qty: 1 },
		{ id: 2, name: "Cake", price: 5, qty: 2 },
	],
}
</script>

<main>
	<ul>
		{#each items as it (it.id)}
			{@const line = it.price * it.qty}
			<li>
				{it.name}: {it.qty} x {it.price} = {line}
				<button onclick={|_| it.qty = it.qty + 1}>+</button>
			</li>
		{/each}
	</ul>
	<p>Total: {total(model)}</p>
</main>
```

There are two tools for this.

A function in the `<script>` is a plain Roc function. `total` takes the model, which you can pass as `model`, and returns a number. Use it in any hole, `{...}`.

`{@const line = ...}` gives a name to a value inside a block, such as the body of an `{#each}`. With the name, you do not have to repeat a formula in your holes.

boink finds which fields `total` reads, so after a click on "+" only the places that depend on `items` are computed again. A write to another field would not run `total` again.

Because the total is computed and never stored, it cannot become out of date.

## Try it

- Add a `count` function, `m.items.len()`, and show "3 items".
- Show the total with `{#if total(model) > 20}Free delivery!{/if}`.

Next: [9. Match](../09-match)
