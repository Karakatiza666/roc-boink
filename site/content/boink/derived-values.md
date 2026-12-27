---
description: "Compute totals, counts and labels from the model with functions of the script, and {@const}."
---

You can compute a total, a count or a label from the model, so do not store it. Compute it with a function of the script, and call the function in the markup.

```boink Page.boink
<script lang="roc">
import core.Ctx

Todo : { id : U64, title : Str, done : Bool }

Model : { todos : List(Todo), heading : Str }

left : List(Todo) -> U64
left = |todos| todos.keep_if(|t| !t.done).len()

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { todos: [{ id: 1, title: "Tea", done: Bool.False }], heading: "Today" }

expect left([{ id: 1, title: "a", done: Bool.False }, { id: 2, title: "b", done: Bool.True }]) == 1
</script>

<main>
	<h1>{heading}</h1>
	{#each todos as todo (todo.id)}
		<label>
			<input type="checkbox" bind:checked={todo.done} />
			{todo.title}
		</label>
	{/each}
	<p>{left(todos)} left</p>
</main>
```

boink finds what `left` reads, which is the list and the field `done` of each todo. When you tick a box, Boink computes the paragraph again. A change of `heading` or of a title does not. There is nothing to declare, and the value cannot get out of date, because it is not stored.

## Give the function what it needs

| Call | The place reads |
|---|---|
| `{left(todos)}` | What `left` reads of `todos`: the list and each `done` |
| `{total(model)}` | What `total` reads of the model |

A function can take the whole model. boink then reads the function to find which fields it uses. When boink cannot follow a call, the place reads everything. `boink explain` reports which of the two happened, and why.

There is no cache. Each place that calls the function runs it when a field that the function reads changes.

A function in a hole, `{expr}`, must be called. `{left}` alone is the error `FUNCTION HOLE`.

## A name inside a block

`{@const}` names a value inside a block, such as the body of an `{#each}`. It saves you from writing a formula twice:

<!-- with
Model : { items : List({ id : U64, name : Str, price : U64, qty : U64 }) }
-->

```boink
<ul>
	{#each items as item (item.id)}
		{@const line = item.price * item.qty}
		<li class:big={line > 100}>{item.name}: {line}</li>
	{/each}
</ul>
```

See [`{@const}`](/docs/boink/const).

## Test it

A function of the script is plain Roc, so an `expect` beside it tests it with no view and no browser:

```sh
boink test app.roc
```
