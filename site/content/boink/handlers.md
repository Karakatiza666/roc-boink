---
description: "A handler is a list of statements that write the model, and it runs on a click or another event."
---

A **handler** runs when something happens, such as a click. It is Roc code in braces that writes the [model](/docs/boink/model).

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { count : I64, step : I64, name : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0, step: 1, name: "" }
</script>

<main>
	<button onclick={|_| count = count + step}>Add {step}</button>
	<button onclick={|_| step = step + 1; count = 0}>Faster, from zero</button>
	<button onclick={|_| if count > 0 { count = 0 }}>Reset</button>
	<input value={name} oninput={|text| name = text} />
	<p>{name} {count}</p>
</main>
```

The name between the bars is the event's data. Write `_` when you do not read it. For `oninput` it is the text of the field. For `onkeydown` it is a key event with `key`, `code`, `mods` and `repeat`. See [on events](/docs/boink/events).

## Statements

The body is a Roc block. Put each statement on its own line, or split them with `;`. A later statement reads what an earlier one wrote.

| Statement | What it does |
|---|---|
| `count = count + 1` | Writes a field of the model |
| `user.name = text` | Writes a field of a record |
| `model = reset(model)` | Writes the whole model |
| `item.done = !item.done` | Writes a field of the item of an [`{#each}`](/docs/boink/each) |
| `drop(item)` | Removes the item from its list |

The left side of `=` is a path: a name, with fields after it.

## Control flow

`if`, `match`, `for`, `while` and local names work as in Roc. An `if` needs no `else`. In a `match`, a branch that writes has braces:

```boink
<script lang="roc">
import core.Ctx

Model : { total : I64, log : List(Str) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { total: 0, log: [] }
</script>

<main>
	<input onkeydown={|e|
		match e.key {
			"ArrowUp" => { total = total + 1 }
			"ArrowDown" => {
				amount = 1
				total = total - amount
				log = log.append("down")
			}
			_ => {}
		}
	} />
	<p>{total} ({log.len()} times down)</p>
</main>
```

Here `amount` is a local name. It exists only in the handler.

A write cannot be inside a lambda or inside the right side of another write. That is the error `WRITE`. Use a `for` loop instead. A handler has no `return` (the error `RETURN`).

## Handlers that do more

A handler with one parameter only computes the next model. To wait, to log, to move the focus or to send a request, a handler takes a second parameter, [`ctx`](/docs/boink/ctx).

Put logic that several handlers share in a function of the script. See [reducers](/docs/boink/reducers).

> [!NOTE]
> A handler always names its parameter. `onclick={count = 0}` is the error `HANDLER PARAMETER`. Write `onclick={|_| count = 0}`.
