# 15. Testing

A view is a function of the model, so you can test it without a browser. Put an `expect` in the script and run `boink test`.

```html
<script lang="roc">
import core.Ctx
import core.TestHost

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

expect {
	page = TestHost.start(view, { count: 0 }).fire_on("button", 0, "click", "")
	page.html() == "<main><button>1</button></main>"
}
</script>

<main>
	<button onclick={|_| count = count + 1}>{count}</button>
</main>
```

```sh
boink test app.roc
```

`TestHost` is a page for tests that needs no browser. `TestHost.start(view, model)` mounts your `view` on a model. `.fire_on("button", 0, "click", "")` clicks the first element that matches `button`, and `.html()` returns the page as text. An `expect` passes when its last line is true.

You can fire only pure handlers this way. An `expect` cannot run effects, so a handler that takes a `ctx` cannot be fired here. That is one reason to keep most of your logic in pure handlers.

Boink also has a rule: the page that you get by updating must equal the page that you get by drawing again from the model. `page.lawful()` is `Bool.True` when the two pages are equal, so you can add it to an `expect`.

## Try it

- Change `1` to `2` in the expected text and run the test to see how a failure looks.
- Click twice: add another `.fire_on(...)` before `page.html()`.

Next: [The web, 1. Fetch](../../web/01-fetch)
