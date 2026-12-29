---
description: "Test a Boink app with expect and boink test: its functions, its views with TestHost, its tasks and the running app."
---

A view is a function of the model, so most of an app can be tested without a browser. Write `expect` lines in the script of a template or in a Roc module, and run:

```sh
boink test app.roc
```

It runs `roc test` on the app and its modules. An `expect` passes when its last value is true.

## Test a view

`core.TestHost` is a page in memory. It mounts a view on a model, fires handlers and prints the result:

```boink Counter.boink
<script lang="roc">
import core.Ctx
import core.TestHost

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

expect {
	page = TestHost.start(view, { count: 0 }).fire_on("button", 0, "click", "")
	page.html() == "<main><button>1</button></main>" and page.lawful()
}
</script>

<main>
	<button onclick={|_| count = count + 1}>{count}</button>
</main>
```

| Call | Does |
|---|---|
| `TestHost.start(view, model)` | Mounts the view |
| `.fire_on(selector, n, event, data)` | Runs the handler of the `n`th element that matches |
| `.html()`, `.model()` | The page as text, and the model |
| `.lawful()` | Whether the updated page equals a new render of the model. Boink must keep this true |
| `.writes()`, `.evals()` | The page changes and the holes computed in the last step |
| `.tasks()`, `.awaits()` | The task nodes and the `{#await}` blocks that are mounted |

`TestHost` runs no task. `fire_on` runs only pure handlers: a handler that takes `ctx` stops the test with a message, because an `expect` cannot run effects. A handler with a list edit such as `rows = rows.swap(0, 2)` on a shown list is one of these. So keep logic in pure functions, and test the functions too.

## Test a task

A task takes its effects from `io`, so a test can give the task its own `io`. `Io.scripted(model, answers)` answers HTTP requests from a list and returns from `sleep!` at once:

```roc
io = Io.scripted({ query: "roc" }, [
	{ method: "GET", url: "/search?q=roc", status: 200, body: "three hits" },
])
```

A task is effectful, so call it from a Roc program with a `main!`, not from an `expect`. This `io` drops the writes of the task, so test what the task computes.

## Test the running app

| Platform | How |
|---|---|
| Web | Playwright or another tool, on the check build |
| DVUI | [Test scripts](/docs/dvui/testing) that click and type. Every built app can run them |
| Web, Blitz, DVUI, macOS | Specs, in a checkout of the repository. See [Specs](/docs/macos/specs) for an example on macOS |

This makes the check build of a web app:

```sh
boink build --check app.roc
```

This build includes the render law check. So the tool can check after each step that the updated page equals a new render of the model.

**Specs** are `.scm` files beside an app that click, type, stub HTTP and check the page. The specs run on the web, Blitz, DVUI, macOS and a test platform. Running them needs a checkout of the repository (`zig build spec-native`, `spec-web`). See `docs/BOINK_SPECS.md` there.
