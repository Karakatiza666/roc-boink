# 3. Reducers

This lesson puts the logic of many buttons into one function, a reducer. When many buttons change the same data, the logic is spread over the markup. Put it in one function that takes the data and an action, and returns the new data.

```html
<script lang="roc">
import core.Ctx
import core.TestHost

Cart : { apples : U64, pears : U64, paid : Bool }

Action : [AddApple, AddPear, Pay, Empty]

step : Cart, Action -> Cart
step = |cart, action|
	match action {
		AddApple => { ..cart, apples: cart.apples + 1 }
		AddPear => { ..cart, pears: cart.pears + 1 }
		Pay => { ..cart, paid: Bool.True }
		Empty => { apples: 0, pears: 0, paid: Bool.False }
	}
```

A handler only states what happened:

```html
<button onclick={|_| cart = step(cart, AddApple)}>Apple</button>
```

`Action` is a tag union, and `match` must cover all of it. If you add an action and forget its branch, the check fails.

The function is plain Roc, so test it with `expect`. A `TestHost` expect checks that the button and the page are connected:

```roc
expect step({ apples: 1, pears: 0, paid: Bool.False }, AddApple).apples == 2
```

```roc
expect {
	page = TestHost.start(view, { cart: { apples: 0, pears: 0, paid: Bool.False } })
	page.fire_on("button", 0, "click", "").html().contains("<p>1 apples, 0 pears</p>")
}
```

```sh
boink test app.roc
```

A reducer adds no cost to screen updates, because boink reads it and finds which fields each action changes. `boink explain Page.boink` shows it:

```
Page.boink:34:23  handler  click, no list  writes cart.apples (step, AddApple)
```

So after "Apple", only the text that reads `cart.apples` is updated. See [GUIDE.md](../../../docs/GUIDE.md#reducers-a-write-through-a-script-function) for more.

## Try it

- Delete the `Pay` branch and run `boink check app.roc`.
- Add an action `AddApples(U64)` and a button "Six apples". Then run `boink explain Page.boink` again.

Next: [4. Snippets](../04-snippets)
