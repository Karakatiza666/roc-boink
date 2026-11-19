import html.Html exposing [attr, el, text_of]
import core.View

## A composable: the cart, its actions and its view. Any model or part with
## `shared.cart` (`Cart.In`) can use it.
Cart :: [].{
	State : { count : U64, cents : U64 }

	In(q, r) : { shared : { cart : Cart.State, ..q }, ..r }

	init : Cart.State
	init = { count: 0, cents: 0 }

	count : Cart.In(q, r) -> U64
	count = |m| m.shared.cart.count

	## Add `n` pieces of `cents` each.
	add : U64, U64, Cart.In(q, r) -> Cart.In(q, r)
	add = |n, cents, m| {
		c = m.shared.cart
		{ ..m, shared: { ..m.shared, cart: { count: c.count + n, cents: c.cents + n * cents } } }
	}

	## "cart: 3".
	badge : {} -> View(Cart.In(q, r))
	badge = |{}| el("span", [attr("class", "cart")], [text_of(|m| "cart: ${Cart.count(m).to_str()}")])
}

expect Cart.count(Cart.add(2, 150, { shared: { cart: Cart.init } })) == 2
