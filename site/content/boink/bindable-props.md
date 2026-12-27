---
description: "Let a component change its parent's state with Binds and bind:."
---

A [prop](/docs/boink/props) gives a value to a component. A **bindable prop** also lets the component write it. For example, a stepper changes a number that the parent owns.

The component lists its bindable props in `Binds`, and reads and writes them by name:

```boink Stepper.boink
<script lang="roc" component>
Binds : { n : I64 }
Props : { label : Str }
</script>

<span>
	{label}
	<button onclick={|_| n = n - 1}>-</button>
	<b>{n}</b>
	<button onclick={|_| n = n + 1}>+</button>
</span>
```

With `bind:`, the parent states which part of its state each bindable prop is:

```boink Page.boink
<script lang="roc">
import core.Ctx
import Stepper

Model : { adults : I64, kids : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { adults: 2, kids: 0 }
</script>

<main>
	<Stepper label="Adults" bind:n={adults} />
	<Stepper label="Kids" bind:n={kids} />
	<p>Table for {adults + kids}.</p>
	<button onclick={|_| kids = 0}>No kids</button>
</main>
```

A click in the first stepper writes `adults`, and the paragraph changes. The parent can write the field too, and the stepper shows it. The component keeps no copy, so there is only one value, in the parent's model.

## What you can bind

A bind is a path: a field of the model or of an `{#each}` item, with fields after it.

| Use | The component writes |
|---|---|
| `bind:n={adults}` | The field `adults` |
| `bind:n={party.adults}` | A field of a record |
| `bind:n={guest.count}` in an `{#each}` | A field of that item |

A value that is computed, such as `adults + 1`, is not a place and cannot be bound. That is the error `BIND`.

## Several binds, or one record

Each bind can come from a different place. A component that works on a record as a whole has one bind of the record's type, such as `Binds : { c : Counted }`, used as `<Card bind:c={tea} />`.

A parent that stores the bound values together can use the component's type for them: `total : Stepper.Binds`.

## Rules

Every field of `Binds` needs its `bind:` at each use. These are errors, with the name `COMPONENT PROP`:

- a field of `Binds` with no `bind:`
- a value given to a bindable prop without `bind:`
- `bind:` on a name that is in `Props` or nowhere

A path of the wrong type is a type error of Roc at the tag.
