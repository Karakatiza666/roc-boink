---
description: "Make a component in its own .boink file and give it values with props."
---

A **component** is a `.boink` file that other templates use as an element. Its script tag has the word `component`, and it declares the values that it takes in `Props`.

```boink Greeting.boink
<script lang="roc" component>
Props : { who : Str, excited : Bool }
</script>

<p class="greeting">
	Hello, {who}{if excited "!" else "."}
</p>
```

To use it, `import` the file and write its name as a tag:

```boink Page.boink
<script lang="roc">
import core.Ctx
import Greeting

Model : { names : List(Str) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { names: ["Ada", "Grace"] }
</script>

<main>
	<Greeting who="everyone" excited={Bool.True} />
	{#each names as name (name)}
		<Greeting who={name} excited={Bool.False} />
	{/each}
</main>
```

## Give a value

| At the use | The prop gets |
|---|---|
| `who="everyone"` | The text |
| `who={name}` | The value of the expression |
| `level={3}` | A number of the type that `Props` declares, such as `U64` |

The type in `Props` is the type of the value. It can use types that the component's script imports or defines. A value of another type is a type error at that place.

A use gives every prop. A missing one is the error `COMPONENT PROP`, and an attribute that `Props` does not have is a warning with the same name.

## Props are read only

A component reads a prop by its name. It cannot write it. When the value changes in the parent, the places in the component that read it are updated.

To change something of the parent, use a [bindable prop](/docs/boink/bindable-props).

## What a component cannot do

- It has no model and no `init!`. The name `model` in it is the error `COMPONENT`.
- Its handlers take no [`ctx`](/docs/boink/ctx). [`<boink:effect>`](/docs/boink/boink-effect) works in it.

A use can also put markup between the tags, which the component places in its own markup. See [`{#render}`](/docs/boink/render-slot).
