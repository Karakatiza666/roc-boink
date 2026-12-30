---
description: "A .boink file is a single-file component: a script, markup and styles, with an explicit set of what other files can use."
---

A `.boink` file is a single-file component: one view together with its code, written as a Roc script and HTML-like markup. boink compiles `Counter.boink` into the Roc module `Counter`, so the file name starts with a capital letter.

## The parts of a file

```boink Counter.boink
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<main>
	<style>
		b { color: teal; }
	</style>
	<button onclick={|_| count = count + 1}>Add</button>
	<b>{count}</b>
</main>
```

| Part | What it contains |
|---|---|
| `<script lang="roc">` | Imports, types, constants and functions |
| `<script public lang="roc">` | What other files can use. Most files have none |
| Markup | Elements, [blocks](/docs/boink/if) such as `{#if}`, and Roc expressions in `{...}` |
| `<style>` | CSS, inside the root element. On the web and Blitz only. See [CSS on the web](/docs/web/css) and [on Blitz](/docs/blitz/css) |

The markup has one root element. Two sibling elements at the top level are the error `ONE ROOT`, so wrap them in an element.

The script is plain Roc, so `import` works as usual. `import core.Ctx` imports a module of a package that `app.roc` names, and `import Card` imports `Card.boink` or `Card.roc` from the same directory.

## Kinds of file

| Kind | How to tell | What it has |
|---|---|---|
| App template | `app.roc` connects it to the platform | [`Model`](/docs/boink/model) and `init!` |
| Component | `<script lang="roc" component>` | [`Props`](/docs/boink/props) and [`Binds`](/docs/boink/bindable-props), no model |
| Page or layout | A file in `routes/` | See [Routing](/docs/boink/routing) |

## Names that boink reads

boink reads certain names of a script from outside the file. Declare them in `<script>`, and other files can use them without further declaration.

| File | Values | Types |
|---|---|---|
| App template | `init!` | `Model` |
| Component | none | `Props`, `Binds` |
| Page (`routes/.../Page.boink`) | `init`, `guard`, `screen`, `pages` | `Model` |
| Root layout (`routes/Layout.boink`) | `init`, `guard`, `tabs` | `Model` |
| Other layout | `init`, `guard` | `Model` |

To give the model type another name, write `<script lang="roc" model="State">`.

A misspelled name, such as `gaurd` in a page, is a definition that nothing reads, and boink warns with `NEAR NAME`.

## Share your own names

Everything else in `<script>` is private to the file. Put what other files need in `<script public>`. This component exposes the type of its data and a value of that type there:

```boink Card.boink
<script lang="roc" component>
Binds : { card : Counted }
</script>

<script public lang="roc">
Counted : { name : Str, count : U64 }

empty : Str -> Counted
empty = |name| { name, count: 0 }
</script>

<button onclick={|_| card.count = card.count + 1}>{card.name}: {card.count}</button>
```

Another file qualifies each name with the module name:

```boink Shop.boink
<script lang="roc">
import core.Ctx
import Card

Model : { tea : Card.Counted }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { tea: Card.empty("Tea") }
</script>

<main>
	<Card bind:card={tea} />
</main>
```

Inside `Card.boink`, both script blocks and the markup use these names without a prefix. A name cannot be defined in both blocks (`NAME CLASH`).

## See the Roc code

`boink emit` prints the Roc module that boink generates from a file. You do not need it to write an app:

```sh
boink emit Counter.boink
```

`boink dev`, `check`, `build` and `test` run this step for you.
