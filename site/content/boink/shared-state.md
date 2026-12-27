---
description: "Share state between parts of an app with fields of the model, components with binds, layout state and composable modules."
---

State that many parts of an app use is in the model, like all state. There is no store outside it. The difference is how each part accesses it.

| Where the code is | How it accesses shared state |
|---|---|
| The app template | It names the field: `{auth.user}` |
| A component | The parent passes it: a [prop](/docs/boink/props) to read it, a [bindable prop](/docs/boink/bindable-props) to change it |
| A page under `routes/` | It names the state of a layout above it, such as `root.user` ([Routing](/docs/boink/routing)) |
| A view written in Roc | It is typed on any part that has a `shared` field. See [Views written in Roc](/docs/boink/shared-state#views-written-in-roc) |

## A module for one kind of state

Put the type, the start value and the functions of one kind of state in a Roc module, such as `Auth.roc`:

```roc Auth.roc
Auth :: [].{
	State : { user : Str }

	init : Auth.State
	init = { user: "" }

	logged_in : Auth.State -> Bool
	logged_in = |a| a.user != ""

	log_in : Str, Auth.State -> Auth.State
	log_in = |name, a| { ..a, user: name }
}
```

The app keeps one value of that type in its model, and every place uses the same functions:

```boink App.boink
<script lang="roc">
import core.Ctx
import Auth

Model : { auth : Auth.State, count : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { auth: Auth.init, count: 0 }
</script>

<main>
	<p>{if Auth.logged_in(auth) auth.user else "guest"}</p>
	<button onclick={|_| auth = Auth.log_in("ann", auth)}>Log in</button>
	<button onclick={|_| auth = Auth.init}>Log out</button>
	<button onclick={|_| count = count + 1}>{count}</button>
</main>
```

A component that must change the state takes it as a bindable prop: `<LoginButton bind:auth={auth} />`. Every place that reads `auth` updates.

## Views written in Roc

A view written in Roc (not in a template) can use shared state without a parent that passes it down. Keep the shared state in a `shared` field of the model. A module then types its views and actions on any record that has the field:

```roc Login.roc
import html.Html exposing [el, on_click, text_of]
import core.View

Login :: [].{
	State : { user : Str }

	## A model or a part with the login state.
	In(q, r) : { shared : { auth : Login.State, ..q }, ..r }

	toggle : {} -> View(Login.In(q, r))
	toggle = |{}|
		el(
			"button",
			[on_click(|m| { ..m, shared: { ..m.shared, auth: { user: "ann" } } })],
			[text_of(|m| if m.shared.auth.user == "" "Log in" else m.shared.auth.user)],
		)
}
```

`Login.toggle({})` works at the root and in any part that has the same field. To give a part of the model the shared state, mount it with one of these:

| Function | The part of the view |
|---|---|
| `Html.focus(lens, view)` | The part only |
| `Html.focus_with(lens, Lens.shared({}), view)` | `{ local, shared }`: the part and the shared state |
| `Html.each_with(list_lens, key, Lens.shared({}), item)` | `{ local, shared }` for each item |

An item of an `each_with` list can read the shared state, so a write that reaches the list refreshes all its items. A plain `each` over pairs of an item and the shared state type-checks, but leaves items out of date. Use `each_with` instead. The repository has a complete app in `examples/shared_l3`.

`{@render Login.toggle at p}` puts such a view in the root of an app template. See [`{@render ...}`](/docs/boink/render-view).
