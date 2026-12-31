---
description: "Test a Boink app with expect and boink test: its functions, its views with TestHost, its tasks, and specs of the running app on each platform."
---

A view is a function of the model, so most of an app can be tested without a browser. Write `expect` lines in the script of a template or in a Roc module, and run:

```sh
boink test app.roc
```

It runs `roc test` on the app and its modules, then the [specs](#specs) of the app. An `expect` passes when its last value is true. When `Build.roc` names a server, `boink test` also checks the server file.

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

## Specs

A spec is a `.scm` file in the `specs/` directory of the app. It clicks, types and checks the page, as a user does. `boink test` runs the specs after the `expect`s:

```scheme
(test "counter goes up and down"
  (setup)
  (steps
    (click (role button :name "+"))
    (click (role button :name "+"))
    (expect-text (css "b") "2")
    (click (role button :name "-"))
    (expect-text (css "b") "1")))
```

```sh
$ boink test
specs (native): counter.scm  passed 5 of 5
specs (native): 1 of 1 passed
```

Each template of `boink new` has a spec, so a new app passes `boink test` at once. A spec with no `(app ...)` tests the app of its directory. `(app "PATH")` names another app, with a path from the app directory.

| Option | What it does |
|---|---|
| `--host=H` | The host that runs the specs. See the table below |
| `--spec=GLOB` | Only the specs whose file name matches, such as `--spec='counter*'` |
| `--no-specs` | Only the `expect`s |
| `--specs-only` | Only the specs |
| `--bless` | Writes the golden `NAME.verdict` beside each spec. When a golden is there, the lines of the run must be equal to it |
| `--flavor=check` or `release` | `web` only: the build that the specs run on. `check` is the default, and only it runs `expect-law` |
| `--install-browser` | `web` only: downloads the browser of the web specs into the cache of boink, then stops |

The exit code is 0 when all pass, 1 when an `expect` or a spec fails, and 2 for a bad command line or a host that cannot run here.

## The hosts of the specs

Without `--host`, the specs run on the host of the app's platform.

| `--host` | Runs the app | Default for | Where |
|---|---|---|---|
| `native` | In memory, with no browser | Web apps | x86_64 Linux |
| `web` | In headless Chromium, on the check build. A server of `Build.roc` runs behind it | | Linux, macOS |
| `blitz` | On the spec driver of Blitz, with no window | Blitz apps | x86_64 Linux |
| `dvui` | On the spec driver of DVUI, with no window | DVUI apps | x86_64 Linux |
| `macos` | On the Linux test host of the macOS platform, or on AppKit views on an arm64 Mac | macOS apps | x86_64 Linux, Mac |
| `android` | On the Linux test host of the Android platform | Android apps | x86_64 Linux |

iOS has no spec host yet. Use `--no-specs` there.

An app on a release URL needs no checkout of the repository: boink downloads the host of the same release and checks its SHA-256. A host that cannot run a step of a spec gives one `error` line, and the spec fails. `(setup (hosts web dvui))` limits a spec to some hosts, and `(only macos STEP ...)` limits steps to some hosts.

Some steps are for one kind of host:

| Steps | For |
|---|---|
| `host-answer`, `host-event`, `expect-host` | The answers and the events of the system on the macOS hosts: a picked file, a permission, a notification click, a region. See [Specs](/docs/macos/specs) |
| `answer-js`, `emit-js`, `expect-js-call`, `expect-js-listening`, `emit-component` | [JavaScript effects](/docs/web/javascript-effects) and components, on `native` and `web` |

The full list of steps is in `docs/BOINK_SPECS.md` of the repository.

## Other tools

| Platform | How |
|---|---|
| Web | Playwright or another tool, on the check build: `boink build --check app.roc`. This build has the render law check, so the tool can check after each step that the page equals a new render of the model |
| DVUI | [Test scripts](/docs/dvui/testing) that click and type. Every built app can run them |
