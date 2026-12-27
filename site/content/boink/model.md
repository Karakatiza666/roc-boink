---
description: "The model is the state of a Boink view: one Roc record that the markup reads and the handlers write."
---

The **model** is the state of your app. It is one Roc record. The markup reads its fields, and [handlers](/docs/boink/handlers) write them.

## Declare it

Two names in the `<script>` make the model: the type `Model`, and the function `init!`, which gives the first value.

```boink Page.boink
<script lang="roc">
import core.Ctx

Item : { id : U64, name : Str }

Model : { title : Str, items : List(Item), open : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { title: "Shopping", items: [{ id: 1, name: "Tea" }], open: Bool.True }
</script>

<main>
	<button onclick={|_| open = !open}>{title}</button>
	{#if open}
		<ul>
			{#each items as item (item.id)}
				<li>{item.name}</li>
			{/each}
		</ul>
	{/if}
</main>
```

A field can have any Roc type: numbers, strings, lists, records and tags.

`init!` runs once, at the start. Its first argument is a string from the platform, and most apps do not use it. The second is a [`ctx`](/docs/boink/ctx), which starts work at the start of the app.

## Read it

In the markup, a field is in scope by its name: `{title}`, not `{model.title}`.

The name `model` is the whole record. Use it to pass the model to a function, as in `{total(model)}`. See [derived values](/docs/boink/derived-values).

A definition in the script cannot have the name of a field. That is the error `NAME CLASH`.

## Change it

A handler changes the model with an assignment:

<!-- with
Model : { title : Str, count : I64 }
-->

```boink
<div>
	<button onclick={|_| count = count + 1}>{count}</button>
	<p>{title}</p>
</div>
```

After the click, Boink updates the places that read `count`. The `<p>` reads only `title`, so it is not computed again. You do not declare which place reads which field, and you never ask for a redraw.

A change that does not go through the model does not appear on the page. Keep in the model what the view shows and what can change.

## See what reads what

`boink explain` lists, for each place in the markup, what it reads, and for each handler what it writes:

```sh
boink explain Page.boink
```

## Other places for state

A [component](/docs/boink/props) has no model of its own. It works on fields of its parent's model through [bindable props](/docs/boink/bindable-props). State that many components use can be in [shared state](/docs/boink/shared-state). Each page of a routed app has its own model. See [Routing](/docs/boink/routing).
