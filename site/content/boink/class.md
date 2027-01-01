---
description: "Turn a CSS class on and off with class:name."
---

`class:name={cond}` puts the class `name` on an element while the condition is true.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { hot : Bool, count : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { hot: Bool.False, count: 0 }
</script>

<main>
	<style>
		.badge { padding: 0.3em 0.8em; border-radius: 1em; background: #dde; }
		.badge.hot { background: #e53; color: white; }
		.many { font-weight: bold; }
	</style>

	<p class="badge" class:hot={hot} class:many={count > 3}>{count}</p>
	<button onclick={|_| hot = !hot}>Heat</button>
	<button onclick={|_| count = count + 1}>Add</button>
</main>
```

The condition is a `Bool`, and the name is written as it is. An element can have any number of `class:` directives, beside a `class`.

## A class from a value

For one of several classes, give `class` an expression:

<!-- with
Model : { open : Bool, done : Bool }
-->

```boink
<p class={"card ${if open "wide" else "narrow"}"} class:done={done}>Card</p>
```

With a `class:` on the element, `class` is fixed text or one expression in braces. Text with holes, `{expr}`, in it, such as `class="card {size}"`, is then the error `CLASS`.

## Tailwind

A `class:` name can be a Tailwind class, also one like `md:hover:bg-sky-500/10` or `w-[10px]`. Add `@source "./.boink/app";` to your CSS file, so that Tailwind finds these names. See [Tailwind classes](/docs/web/tailwind).

## Errors

| Error | Cause |
|---|---|
| `CLASS` | `class:name` with no `{...}`, or holes in the text of `class` beside it |
| `ATTRIBUTE NAME` | A character that a name cannot have |
| `type mismatch` (from Roc) | The condition is not a `Bool` |

## Other platforms

`class:` works on the web, Blitz and [DVUI](/docs/dvui/styling), where the classes are those of the app's stylesheet. macOS and phones have no `class:`, so it is the error `UNKNOWN DIRECTIVE`.
