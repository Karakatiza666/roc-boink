---
description: "Show a snippet, a slot or a view built from data with {@render}."
---

`{@render ...}` shows something that is a value or has a name: a [snippet](/docs/boink/snippet), a slot of a component, or a view that Roc code builds. An optional slot with a fallback is written [`{#render ...}`](/docs/boink/render-slot).

| Form | Shows |
|---|---|
| `{@render name(x, y)}` | The [snippet](/docs/boink/snippet) `name`, or in a component the [slot](/docs/boink/render-slot) `name` |
| `{@render expr}` | A view built from data |
| `{@render expr key={k}}` | The same, built again only when `k` changes |
| `{@render Mod.view at field}` | A view of another module that has its own state |

The rest of this page is about views.

## A view built from data

Use this form when the shape of the page is known only at run time. `expr` is a `View({})`, which is a view with no state.

```boink Page.boink
<script lang="roc">
import core.Ctx
import core.View
import html.Html

Model : { tags : List(Str) }

chips : List(Str) -> View({})
chips = |tags| Html.el("ul", [Html.class("chips")], tags.map(|t| Html.el("li", [], [Html.text(t)])))

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { tags: ["roc", "web"] }
</script>

<main>
	<button onclick={|_| tags = tags.append("new")}>Add</button>
	{@render chips(tags)}
</main>
```

`{@render expr}` can be wherever an element can be. When a value that the expression reads changes, the view is built again. If the value is equal to the old one, nothing happens.

To compare, each value needs `is_eq`. A type of your own declares `is_eq : _`. With `key={k}`, where `k` is a `Str`, only `k` is compared:

```
{@render Doc.view(doc) key={doc.id}}
```

A view with no state cannot write the model, so its handlers are left out. A check build prints a line that says so. Text from data is escaped as anywhere else. Take tag and attribute names from a list of your own.

## A view with its own state

`{@render Counter.view at counter}` shows a `View` whose state is the field `counter`, with its handlers. You can use it at the root of an app's template, but not in a component or a list item. A [component](/docs/boink/props) is usually the better choice.

At the root of an app's template, an expression that reads no name of the template, such as `{@render Doc.view("x")}`, is read as this form. For a view with no state there, write `{@render View.stateless(expr)}` or read a field.

## Errors

| Error | Cause |
|---|---|
| `RENDER` | No expression, a wrong option, `key=` twice, or `at` in a component or item |
| `VIEW KEY` | A value that cannot be compared, such as a function. Give a `key=` |
| `RENDER TYPE` (a hint on a Roc error) | A view with state where a `View({})` is needed |
| `NOT IN SCOPE` | An unknown name |

Every platform takes these forms. A view built from data adds code to the app the first time it is used (about 21 KB of wasm on the web). It is compiled at run time for each new shape, so keep the data small.
