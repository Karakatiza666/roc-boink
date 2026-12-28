---
description: "Name a part of a template with {#snippet} and show it in several places, with typed and recursive snippets."
---

A **snippet** is a named part of a template. `{#snippet name(a, b)}` defines it, and [`{@render name(x, y)}`](/docs/boink/render-view) shows it.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { home : Str, work : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { home: "Elm Street", work: "" }
</script>

<main>
	{#snippet field(label, value : Str)}
		<label>{label} <input bind:value={value} /></label>
	{/snippet}

	{@render field("Home", home)}
	{@render field("Work", work)}
	<p>{home} / {work}</p>
</main>
```

## Parameters

When an argument is a path, such as `home`, the parameter is another name for that place. A write through the parameter, here the `bind:`, changes `home`. Any other argument, such as `"Home"`, is read-only, so a write to it is the error `WRITE`.

A parameter may have a type, `value : Str`. Boink then checks each argument against it, and a wrong one is reported at the argument.

A snippet can read what the template can read, not only its parameters. A render gives exactly as many arguments as the snippet has parameters.

## Recursive snippets

A snippet can render itself, for data of any depth. Then each of its parameters needs a type.

```boink Folders.boink
<script lang="roc">
import core.Ctx
import Tree

Model : { tree : Tree }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { tree: Tree.sample }
</script>

<main>
	{#snippet node(n : Tree)}
		{#match n}
			{:case Leaf(name)}<li>{name}</li>
			{:case Dir(name, kids)}<li>{name}<ul>{#each kids as k}{@render node(k)}{/each}</ul></li>
		{/match}
	{/snippet}

	<ul>{@render node(tree)}</ul>
</main>
```

```roc Tree.roc
Tree := [Leaf(Str), Dir(Str, List(Tree))].{
	is_eq : _

	sample : Tree
	sample = Dir("root", [Leaf("a"), Dir("sub", [Leaf("b")])])
}
```

The list in this sample has no key, which a recursive snippet with no handlers allows. The data sets the depth, up to 512 nested elements.

A recursive snippet can also change its data, with handlers and `bind:`. Then it renders the next level in one `{#each}` over a list of the node, such as `{#each n.kids as k (k.id)}`, and it stops at 64 levels. A second place that renders the next level, or a place outside such a list, is the error `REC EDGE`. An argument that reads the parent node is the error `REC ARG`.

A recursive snippet that is not only markup, or a component that renders itself, cannot hold an [`{#await}`](/docs/boink/await) of a task: it is the error `REC PLACE`. Put the `{#await}` in a component of its own, give it what it reads as props, and use that component in the snippet. An `{#await}` of a load is allowed.

## Errors

| Error | Cause |
|---|---|
| `RENDER` | The wrong number of arguments, or `key=` on a snippet |
| `SNIPPET TYPE` | A `:` with no type, or a recursive snippet with a parameter that has none |
| `NOT IN SCOPE` | No snippet or value has that name |
| `WRITE` | A write to a parameter whose argument is not a path |

To give markup to a component, write a `{#snippet}` between its tags. See [`{#render}`](/docs/boink/render-slot). Snippets work the same on every platform.
