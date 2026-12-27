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

`TestHost` is a pretend page. `TestHost.start(view, model)` mounts your `view` on a model. `.fire_on("button", 0, "click", "")` clicks the first element that matches `button`, and `.html()` gives the page as text. An `expect` passes when its last line is true.

Only pure handlers can be fired this way. That is one reason to keep most of your logic in them. An `expect` cannot run effects, so a handler that takes a `ctx` cannot be fired here.

Boink has a rule of its own: the page you get by updating must equal the page you get by drawing again from the model. `page.lawful()` is `Bool.True` when that holds, so you can add it to an `expect`.

## Try it

- Change `1` to `2` in the expected text and run the test to see how a failure looks.
- Click twice: add another `.fire_on(...)` before `page.html()`.

Next: [The web, 1. Fetch](../../web/01-fetch)
