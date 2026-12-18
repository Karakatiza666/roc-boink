app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, class, el, focus, on_click, on_click_with, on_input, prop_of, scope, text, text_of]
import core.View
import core.Ctx
import core.Lens
import core.Io
import Auth
import Cart

# Shared state with composables (docs/BOINK_SHARED_STATE.md). The shared
# state is the `shared` field of the model. `Auth` and `Cart` are composables:
# modules with state, actions and views typed on any model or part that has
# their field in `shared`. Components import them; no parent passes them down.
#
# - The header is at the root: the root model has `shared`.
# - Each product row is an `each_with` item over `Lens.shared({})`: its part is
#   `{ local : Product, shared : Shared }`. "+" writes only the row; "buy"
#   writes the cart, so all rows refresh (they show the cart and the price).
# - The currency buttons are root writes of the shared state (`shared.currency`).
#   All rows refresh too: the list's pair scope names the shared state.
# - The profile is a `focus` of `profile.with_shared(Lens.shared({}))` with its own
#   note and the login.
#
# Labels (docs/BOINK_WRITES.md W2, W4): the list and the profile sit in pair
# scopes, their part then the shared state. "+" and the note write `@local`, their
# part only; the currency buttons write `shared.currency`. On a host with sets a
# write whose labels overlap `shared` refreshes every row, another refreshes the
# writer's row. Without the labels every write refreshes every row (C2: no fingerprint).
Shared : { auth : Auth.State, cart : Cart.State, currency : Str }

Product : { id : Str, name : Str, cents : U64, qty : U64, auto : Bool }

Model : { shared : Shared, products : List(Product), profile : { note : Str } }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	shared: { auth: Auth.init, cart: Cart.init, currency: "USD" },
	products: [
		{ id: "p1", name: "Tea", cents: 400, qty: 0, auto: False },
		{ id: "p2", name: "Cake", cents: 250, qty: 0, auto: False },
		{ id: "p3", name: "Jam", cents: 600, qty: 0, auto: False },
	],
	profile: { note: "" },
}

products : Lens(Model, List(Product))
products = Lens.new(|m| m.products, |m, f| { ..m, products: f(m.products) })

profile : Lens(Model, { note : Str })
profile = Lens.new(|m| m.profile, |m, f| { ..m, profile: f(m.profile) })

# Set the currency of the shared state.
set_currency : Model, Str -> Model
set_currency = |m, c| { ..m, shared: { ..m.shared, currency: c } }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el(
				"header",
				[],
				[
					Auth.badge({}),
					Auth.toggle({}),
					Cart.badge({}),
					el("button", [attr("id", "usd"), on_click(|m| set_currency(m, "USD")).writes("shared.currency")], [text("USD")]),
					el("button", [attr("id", "eur"), on_click(|m| set_currency(m, "EUR")).writes("shared.currency")], [text("EUR")]),
				],
			),
			el("ul", [attr("id", "products")], [scope("products|shared", Html.each_with(products, |p| p.id, Lens.shared({}), row))]),
			scope("profile|shared", focus(profile.with_shared(Lens.shared({})), profile_card)),
		],
	)

row : View(Html.Shared(Product, Shared))
row =
	el(
		"li",
		[],
		[
			el("span", [class("name")], [text_of(|p| p.local.name)]),
			el("span", [class("price")], [text_of(|p| price(p.local.cents, p.shared.currency, Auth.logged_in(p)))]),
			el("span", [class("qty")], [text_of(|p| p.local.qty.to_str())]),
			# A write of the row only: the other rows do not refresh.
			el("button", [class("more"), on_click(|p| { ..p, local: { ..p.local, qty: p.local.qty + 1 } }).writes("@local")], [text("+")]),
			# A reply that writes the row only (W6): in `scope("@local", ...)` the handler and its
			# replies write the row's side of the pair, so only this row refreshes, as for "+".
			# Without the scope a reply writes both sides (the zoom is the whole part) and every
			# row refreshes.
			scope("@local", el("button", [class("later"), on_click_with(later!)], [text("later")])),
			# A task node that writes the row only (W7): in `scope("@local", ...)` the task started
			# by the node writes the row's side, as the reply above. "auto" shows the node.
			scope(
				"@local",
				el(
					"span",
					[],
					[
						el("button", [class("auto"), on_click(|p| { ..p, local: { ..p.local, auto: True } })], [text("auto")]),
						Html.show(|p| p.local.auto, Html.task("bump", bump!)),
					],
				),
			),
			# A write of the shared cart from a row: all rows refresh.
			el("button", [class("buy"), on_click(buy)], [text("buy")]),
			Cart.badge({}),
		],
	)

later! : Html.Shared(Product, Shared), Ctx(Html.Shared(Product, Shared)) => Html.Shared(Product, Shared)
later! = |p, ctx| {
	ctx.after!(20, |q| { ..q, local: { ..q.local, qty: q.local.qty + 1 } })
	p
}

# The task of an "auto" row: one write of its row, then it ends.
bump! : Io(Html.Shared(Product, Shared)) => Try({}, [Canceled])
bump! = |io| {
	io.write!(|q| { ..q, local: { ..q.local, qty: q.local.qty + 1 } })
	Ok({})
}

buy : Html.Shared(Product, Shared) -> Html.Shared(Product, Shared)
buy = |p| {
	n = p.local.qty
	if (n == 0) p else Cart.add(n, p.local.cents, { ..p, local: { ..p.local, qty: 0 } })
}

# Members pay 10 % less. A euro is 90 cents here.
price : U64, Str, Bool -> Str
price = |cents, cur, member| {
	c1 = if (member) cents * 9 // 10 else cents
	c2 = if (cur == "EUR") c1 * 9 // 10 else c1
	cs = c2 % 100
	"${if (cur == "EUR") "€" else "$"}${(c2 // 100).to_str()}.${if (cs < 10) "0" else ""}${cs.to_str()}"
}

profile_card : View(Html.Shared({ note : Str }, Shared))
profile_card =
	el(
		"section",
		[attr("id", "profile")],
		[
			Auth.badge({}),
			Auth.toggle({}),
			el("input", [attr("id", "note"), prop_of("value", |p| p.local.note), on_input(|v, p| { ..p, local: { note: v } }).writes("@local")], []),
			el("span", [class("note")], [text_of(|p| p.local.note)]),
		],
	)

expect price(400, "USD", False) == "$4.00" and price(250, "EUR", True) == "€2.02"
