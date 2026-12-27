---
description: "Build a part of the page again when a value changes, with {#key}."
---

`{#key value}` builds its body again each time the value changes. The old elements are removed and new ones are made.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { chat : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { chat: 1 }
</script>

<main>
	<button onclick={|_| chat = chat + 1}>Next chat</button>

	{#key chat}
		<div>
			<h2>Chat {chat}</h2>
			<textarea placeholder="Draft"></textarea>
		</div>
	{/key}
</main>
```

Type in the field and press the button. The field is empty again, because it is a new element.

## When to use it

Boink normally keeps an element and changes what is in it. Use `{#key}` when a new value means a new thing:

- clear what the browser keeps in an element, such as typed text, scroll or focus
- play an [`in:`](/docs/boink/in-out) animation again
- start the [tasks](/docs/boink/await) of the body again, after canceling the old ones.

For example, this message flies in again on each new attempt:

<!-- with
import html.Anim

Model : { tries : U64 }
-->

```boink
{#key tries}
	<p in:fly={{ x: -20, duration: 200 }}>Wrong code, attempt {tries}</p>
{/key}
```

## The form

The form is `{#key expr}...{/key}`, where `expr` is a Roc expression with a `to_str` method, such as a number or a `Str`. A write that leaves the value as it was changes nothing. To depend on two values, put them in one string: `{#key "${room}/${user}"}`.

`{#key expr as k}` also names the value as `k` inside the block:

<!-- with
Model : { user : { id : U64, name : Str } }
-->

```boink
{#key user.id * 10 as code}
	<p>Code {code} for {user.name}</p>
{/key}
```

The block has no `{:else}`, so `{:else}` is the error `BLOCK MISMATCH`. Empty braces are `EMPTY EXPRESSION`, and a value with no `to_str` is a `missing method` error of Roc.

The key of a list row is a different thing: it identifies the row. See [`{#each}`](/docs/boink/each). The block works the same on every platform.
