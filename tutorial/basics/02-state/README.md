# 2. State

In this lesson, a click handler writes to the model, and the page changes.

```html
<script lang="roc">
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }
</script>

<main>
	<p>Clicked {count} times.</p>
	<button onclick={|_| count = count + 1}>Click me</button>
</main>
```

The new part is `onclick={|_| count = count + 1}`. It is a **handler**, which is a small function that runs when the button is clicked. Inside it, `count` is a field of the model, and `count = count + 1` writes a new value to it.

When the model changes, Boink finds the places in the page that read `count` and updates only those. The `<p>` text changes and nothing else does. You never have to tell the page to redraw.

The `|_|` is the handler's parameter list. The one parameter is the event data. This handler does not use the data, so the parameter is named `_`.

## Try it

- Add a second button that sets `count = 0`.
- Add a second field, `clicks : U64`, and show it too. What happens to the page when you click and only one of them changes?

Next: [3. Handlers](../03-handlers)
