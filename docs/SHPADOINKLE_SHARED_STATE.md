# Shpadoinkle: shared state with composables

Status: release 0.0.1, 2026-11-19. Companion of `docs/ROC_SHPADOINKLE_WITH_SIGNALS.md` ("signals doc") and `docs/SHPADOINKLE_LAYERS_AND_TEMPLATES.md`. Example: `examples/shared/`.

## 1. Goal

| Want | As in |
|---|---|
| State that many components read and write, declared one time, not passed down the component tree | Vue 3 composables (`useAuth()`), Svelte stores, Solid context |
| A component still owns its state, its view and its updates | Shpadoinkle components (`focus`, `each`) |
| Correct and fast updates: the render law holds, and a write still refreshes only the scopes that can change | Signals doc 4.6 |

## 2. Summary

| Part | What |
|---|---|
| Where shared state lives | The `shared` field of the model. The model is still one value |
| A composable | A module: a state type, actions and views, typed on any model or part that has its field in `shared` (an open record type) |
| A component with shared state | Its part is `Html.Shared(Local, Shared)`, a record `{ local, shared }`. It has a `shared` field too, so every composable works in it as at the root |
| Mount in a scope | `Html.focus_shared(local_lens, view)` |
| Mount in list items | `Html.each_shared(list_lens, key, item)` |
| Any shared lens, not the `shared` field | `Html.focus_with`, `Html.each_with`, `Lens.with_shared` |
| Refresh rule | A list of `each_shared` watches a fingerprint of the shared state. When it changes, after any write, all its items refresh. Other writes keep the `each` rules |
| Checks | The test backend (`TestHost`) and the check host follow the same rule. The check host reports a stale fingerprint as a broken promise |

## 3. A composable

A composable is a type module of the app (or of a package) with a namespace type. Its functions are typed on `In(q, r)`, an open record type: any record with a `shared` field that has an `auth` field.

```roc
# Auth.roc
import html.Html exposing [attr, el, on_click, text_of]
import core.View

Auth :: [].{
	State : { user : Str }

	## A model or part with the login state.
	In(q, r) : { shared : { auth : Auth.State, ..q }, ..r }

	init : Auth.State
	init = { user: "" }

	logged_in : Auth.In(q, r) -> Bool
	logged_in = |m| m.shared.auth.user != ""

	log_in : Str, Auth.In(q, r) -> Auth.In(q, r)
	log_in = |name, m| { ..m, shared: { ..m.shared, auth: { user: name } } }

	badge : {} -> View(Auth.In(q, r))
	badge = |{}| el("span", [attr("class", "badge")], [text_of(|m| if Auth.logged_in(m) m.shared.auth.user else "guest")])
}
```

| Part of a composable | Form | Vue 3 |
|---|---|---|
| State type | `State : {...}` and `init` | `ref(...)` in `useAuth` |
| Reads | `In(q, r) -> X` | `computed` |
| Actions | `..., In(q, r) -> In(q, r)` | functions that set refs |
| Views | `{} -> View(In(q, r))` | a component that calls `useAuth()` |
| Effects | `In(q, r), Ctx(In(q, r)) => In(q, r)` with `Html.on_click_with` | `async` functions |

Rules from Roc:

| Rule | Effect |
|---|---|
| A value with a type variable must be a function | A view is `badge : {} -> View(...)`, called as `Auth.badge({})` |
| A record update replaces existing fields only | `{ ..m, shared: { ..m.shared, auth: x } }` works on any `In(q, r)`: the open row keeps the other fields |
| One composable for each field of `shared` | Two composables can be used in one component: its part has both fields |

## 4. The app

```roc
import Auth
import Cart

Shared : { auth : Auth.State, cart : Cart.State, currency : Str }

Model : { shared : Shared, products : List(Product), profile : { note : Str } }

view : View(Model)
view = el("div", [], [
	el("header", [], [Auth.badge({}), Cart.badge({})]),            # at the root
	el("ul", [], [Html.each_shared(products, |p| p.id, row)]),      # in list items
	Html.focus_shared(profile, profile_card),                       # in a scope
])

row : View(Html.Shared(Product, Shared))
row = el("li", [], [
	text_of(|p| price(p.local.cents, p.shared.currency, Auth.logged_in(p))),
	el("button", [on_click(|p| { ..p, local: { ..p.local, qty: p.local.qty + 1 } })], [text("+")]),
	el("button", [on_click(|p| Cart.add(p.local.qty, p.local.cents, p))], [text("buy")]),
	Cart.badge({}),
])
```

| Place | Part type | Reads | Writes |
|---|---|---|---|
| Root | `Model` | all | all |
| `focus_shared(lens, view)` | `Html.Shared(a, Shared)`: `{ local : a, shared : Shared }` | its part and the shared state | its part and the shared state |
| `each_shared(lens, key, item)` | `Html.Shared(a, Shared)` with `local` the item | its item and the shared state | its item and the shared state |
| `focus`, `each` | the part, as before | the part only | the part only |

A component that does not use shared state stays a `View(Part)` with `focus` or `each`. Inside a `Shared` part, `focus(lens, view)` with a lens on `local` makes a part without shared state, and `focus_shared` with a lens on the `Shared` part (for example on `p.local.address`) passes the shared state further down.

## 5. Refresh rule

Rule 4.6 of the signals doc, with the rows for shared state:

| Write | Scopes that refresh |
|---|---|
| Any write at the root, full (`on_click`) | All, as before |
| A write in a `focus_shared` scope (its part or the shared state) | As a write in a `focus`: the root and every unkeyed scope, so all readers of the shared state |
| An item write in an `each_shared` that changes only its item | The item, as in `each`. The fingerprint is the same |
| An item write in an `each_shared` that changes the shared state | The item, then all items of the list: the fingerprint changed |
| A quiet write (`on_at`) of the shared state | All items of each `each_shared` whose fingerprint changed. The quiet promise allows it: the write changes no list |
| A shape write (`on_shape`) that changes the shared state | All kept items of each `each_shared` whose fingerprint changed, and the new items |
| A write in another list or scope that changes the shared state | Each `each_shared` is visited on every refresh from the root, so its fingerprint is compared |

How it works:

| Part | Implementation |
|---|---|
| Core IR | `View.EachBy(kind, keys, watch, item)`: an `each` with a watched text hole. Kind 0 is `each_sel` (the hole gives the selected key), kind 1 is `each_shared` (the hole gives `Str.inspect` of the shared state). One variant for both, so no new variant in each `lift` |
| Lowering | Op 9 with `n` = kind (`platforms/shpadoinkle/Template.roc`) |
| Template compiler | Slot `SLOT_EACH_DEPS` (`platforms/shpadoinkle/host/compile.zig`) |
| Host | `watchChanged` calls the watched hole at each visit of the list and keeps its value. `reconcile` refreshes all items when the fingerprint of an `SLOT_EACH_DEPS` changed, also after a quiet or shape write (`platforms/shpadoinkle/host/host.zig`) |
| Check host | `verify` compares the fingerprint with the kept value: "broken promise: ... the shared state of an each_shared ..." |
| Test backend | `HasDeps` in `packages/core/TestHost.roc`; expects in `tests/unit/SharedTests.roc` |

Why a list must watch: an `each` item reads only its own item (rule 4.6), so the host skips the other items after an item write, a quiet write and a shape write. A plain `each` over pairs of an item and the shared state type-checks, but an item write of the shared state leaves the other items stale. `tests/unit/SharedTests.roc` has this case: the render law breaks.

## 6. Costs

| Cost | Size |
|---|---|
| Fingerprint | `Str.inspect` of the shared state, one time for each `each_shared` at each refresh that visits it. Keep the shared state small: ids and flags, not lists of records. For a large shared value, use `each_with` with a lens to a small part of it |
| A write through a `Shared` part | The part is built from the item and the shared state, the handler runs, then both are written back. The item stays in the model during the handler, so a write to it copies it one time (`each` writes in place) |
| Code | Release, `--opt=speed`: the 22 earlier apps grow 241 to 2,300 bytes (the sum by 11,433 bytes) for the generalized `EachBy` and the host rule. `shared` example: 129,131 bytes |
| Refresh of all items | Only when the fingerprint changed. The `shared` example: "+" in a row writes one text node; "buy" refreshes the three rows |

## 7. Limits

| Limit | Note |
|---|---|
| The shared state is a field of the model | There is no store outside the model, so the render law, hydration and `TestHost` stay as they are. The root `init!` sets it (`Auth.init`) |
| `focus_keyed` scopes that read shared state | A keyed scope states it is disjoint from its siblings. A sibling write of the shared state skips it. Use `focus_shared` (unkeyed). The check host reports a wrong key |
| `each_sel` with shared state | Not combined in one list. Put the selection in the shared state, or use `each_sel` without shared state |
| `on_list` in an `each_shared` item | Not available, as in `each_sel` (a crash at build). Write the list from the root |
| Field name | `Lens.shared`, `focus_shared` and `each_shared` use the field `shared`. `focus_with` and `each_with` take any lens |

## 8. API

| Name | Type |
|---|---|
| `Lens.Shared(a, b)`, `Lift.Shared`, `Html.Shared` | `{ local : a, shared : b }` |
| `Lens.shared` | `{} -> Lens({ shared : a, ..r }, a)` |
| `Lens.with_shared` | `Lens(s, a), Lens(s, b) -> Lens(s, Lens.Shared(a, b))`. The lenses must not overlap |
| `Html.focus_shared` | `Lens({ shared : b, ..r }, a), View(Lens.Shared(a, b)) -> View({ shared : b, ..r })` |
| `Html.focus_with` | `Lens(s, a), Lens(s, b), View(Lens.Shared(a, b)) -> View(s)` |
| `Html.each_shared` | `Lens({ shared : b, ..r }, List(a)), (a -> Str), View(Lens.Shared(a, b)) -> View({ shared : b, ..r })` |
| `Html.each_with` | `Lens(s, List(a)), (a -> Str), Lens(s, b), View(Lens.Shared(a, b)) -> View(s)` |

The same functions are in `core.Lift` for code that does not use the `Html` package.
