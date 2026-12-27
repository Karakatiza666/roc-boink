---
description: "Move the logic of many handlers into one function with typed actions, and keep updates small."
---

When several handlers change the same data, put the logic in one function. It takes the data and an action, and returns the new data. A handler then only says what happened.

```boink Page.boink
<script lang="roc">
import core.Ctx

Cart : { apples : U64, pears : U64, paid : Bool }

step : Cart, [AddApple, AddPear, Pay, Empty] -> Cart
step = |cart, action|
	match action {
		AddApple => { ..cart, apples: cart.apples + 1 }
		AddPear => { ..cart, pears: cart.pears + 1 }
		Pay => { ..cart, paid: Bool.True }
		Empty => { apples: 0, pears: 0, paid: Bool.False }
	}

Model : { cart : Cart }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { cart: { apples: 0, pears: 0, paid: Bool.False } }

expect step({ apples: 1, pears: 0, paid: Bool.False }, AddApple).apples == 2
</script>

<main>
	<button onclick={|_| cart = step(cart, AddApple)}>Apple</button>
	<button onclick={|_| cart = step(cart, AddPear)}>Pear</button>
	<button onclick={|_| cart = step(cart, Pay)}>Pay</button>
	<button onclick={|_| cart = step(cart, Empty)}>Empty</button>
	<p>{cart.apples} apples, {cart.pears} pears</p>
	{#if cart.paid}<p>Thank you!</p>{/if}
</main>
```

The actions are a tag union, and Roc checks that the `match` covers all of them. The function is plain Roc, so `expect` tests it.

## Updates stay small

Boink reads the function and finds what its result can change. After "Apple", it updates only the places that read `cart.apples`.

| Call in the handler | What the handler writes |
|---|---|
| `cart = step(cart, AddApple)` | What that branch changes: `cart.apples` |
| `cart = step(cart, action)`, with an action from data | What any branch changes |
| A function that boink cannot follow | All of `cart` |

The page is correct in all three cases. They differ in how much is computed again.

## What boink can follow

It follows record updates (`{ ..cart, apples: 1 }`), new records, `if`, `match`, blocks with local names, and calls of other functions of the same file.

It writes the whole target when the function has a `!`, a `return`, a `?`, a `var` or a loop, calls a method or a function of another module, or calls itself.

A list counts as one value: a function that changes some rows writes the list. For long lists, write the change as a [list edit](/docs/boink/list-edits) in the handler.

## See what a handler writes

```sh
boink explain Page.boink
```

The report names the function and the action of each handler, or says why it writes the whole value.
