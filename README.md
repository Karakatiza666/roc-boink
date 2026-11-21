# roc-shpadoinkle

> **Frozen: the DVUI desktop platform.** As of 2026-11-21 the DVUI platform (`platforms/dvui`, `packages/dvui`, `docs/dvui`) gets bug fixes only, no new features. The web platform is not affected.
> It is superseded by the Blitz-based `desktop` platform, which is in development.
> It is kept as a working reference and fallback until the new platform reaches parity.
> What was left to do: [docs/gpu/DVUI-FROZEN.md](docs/gpu/DVUI-FROZEN.md).

The [Shpadoinkle](https://shpadoinkle.org/concepts) UI model in [Roc](https://roc-lang.org) for the browser. A view is a pure function of one model, and an event handler is a continuation (`Model -> Model`). There is no `Msg` type and no `update` function to write.

Two ways to run it: as a library on the Joy platform (`Cont`), and on the Shpadoinkle block platform (`platforms/shpadoinkle/`), which updates only the DOM nodes that changed.

For native Linux desktop apps (a GPU UI drawn with DVUI, plus tasks, HTTP(S), stdio and WebSockets), see [docs/dvui/README.md](docs/dvui/README.md); that platform is frozen (below). The design is in [docs/ROC_SHPADOINKLE_WITH_SIGNALS.md](docs/ROC_SHPADOINKLE_WITH_SIGNALS.md), and the layers in [docs/SHPADOINKLE_LAYERS_AND_TEMPLATES.md](docs/SHPADOINKLE_LAYERS_AND_TEMPLATES.md).

The block platform has three layers, each its own Roc package:

| Layer | Directory | Release name | Header alias | Content |
|---|---|---|---|---|
| 1, block runtime | `platforms/shpadoinkle/` | `shpadoinkle-signals` | `pf` | Template lowering, hosted effects, the Zig host (`targets/wasm32/host.wasm`), `www/runtime.js` |
| 2, core | `packages/core/` | `shpadoinkle` | `core` | `View` (the view IR and its static render), `Lift` and `Lens` (typed lifting), `Ctx` and `Await` (effects), `Out`, `Attr`, `TestHost` (pure test backend) |
| 3, HTML frontend | `packages/html/` | `shpadoinkle-html` | `html` | `Html`: `el`, `text_of`, `on_click`, `each`, `focus`, subscriptions |

The platform and `html` depend on `core`. An app depends on all three, with the same `core` path or URL, so all of them see one nominal `View` type. The release name is the name of a bundle in a release (`urls.txt`, `CHANGELOG.md`); the header alias is the short name an app header gives it (Roc aliases cannot contain `-`).

## Layout

| Path | Content |
|---|---|
| `platforms/shpadoinkle/` | Layer 1, the block platform: `main.roc`, `Template.roc`, `Host.roc`, the Zig host (`host/`), `www/` (`runtime.js`, dev server), `law/` (render law check on and off) |
| `packages/core/` | Layer 2 package: `View`, `Lift`, `Lens`, `Ctx`, `Await`, `Out`, `Attr`, `TestHost` |
| `packages/html/` | Layer 3 package: `Html` |
| `examples/` | Apps on the block platform. A file (`counter.roc`) or a directory with `app.roc`, optional `www/` and `tests/` (`todomvc/`, `shared/`) |
| `tests/unit/` | Expects that need both packages (TestHost checks of `Html` views, TodoMVC, shared state). Not released |
| `tests/e2e/` | Browser tests of the examples (`run.roc`, `Browser.roc`, `*_test.roc`) |
| `hostlib/` | Host code shared by the block host and the Joy host |
| `reference/joy/` | Fork of the [Joy](https://github.com/niclas-ahden/joy) platform with its host ported to Zig, with its examples and tests (see `reference/joy/UPSTREAM.md`). A reference for sizes and behavior |
| `reference/cont/` | `Cont`: Shpadoinkle continuations as the `Msg` of a Joy app |
| `reference/calculator/` | A Joy app with `Cont`, and its Node harness. `examples/calculator_shp/` is the same app on the block platform |
| `experiments/` | Design prototypes |
| `scripts/` | `fetch-tools.sh` (toolchain), `roc-build-app.sh`, `e2e.sh`, `e2e-shp.sh`, `bench.sh`, `prerender.mjs` (used by the build), `release.sh` (release bundles) |
| `build.zig` | Builds both hosts, the apps, and runs the tests |

## Setup

Requirements: Linux (x86_64 or arm64), `curl`, `python3`, Node 22 or later. `npm` for the browser suite only.

```sh
scripts/fetch-tools.sh    # Zig 0.17.0, Roc nightly 2026-11-15-f25da45 (from .roc-version), Playwright 1.64.0 and Chromium into tools/
```

## Build and test

| Command | Result |
|---|---|
| `tools/zig/zig build` | Joy host into `reference/joy/platform/targets/wasm32/host.wasm`, block hosts into `platforms/shpadoinkle/targets/` |
| `tools/zig/zig build apps` | Every app to wasm: `examples/` into `build/<opt>/`, the Joy examples and test apps into `reference/joy/build/<opt>/`, `reference/calculator/www/app.wasm` |
| `tools/zig/zig build test` | Roc expects (Joy platform, package, block platform), Zig unit tests, platform harnesses, app harnesses, the allocator tests (`tests/alloc/`, through the wasm driver `hostlib/test/alloc_driver.zig`) |
| `tools/zig/zig build e2e` | Both browser suites in headless Chromium, one after the other: Joy (`reference/joy/tests/e2e/`, `reference/joy/examples/todomvc/tests/`), then Shpadoinkle |
| `tools/zig/zig build e2e-shp` | Only the Shpadoinkle browser suite |
| `tools/zig/zig build bench` | js-framework-benchmark operations on both hosts. Same ports as `e2e`: do not run both at once |
| `tools/zig/zig build release` | Bundles `shpadoinkle` (`packages/core`), `shpadoinkle-html` (`packages/html`) and `shpadoinkle-signals` (the block platform, release and check flavors) into `dist/<version>/` (see [Release](#release)) |

| Option | Default | Effect |
|---|---|---|
| `-Dopt=speed\|size\|dev` | `speed` | Roc optimization level for apps |
| `-Dsmall-buffers` | off | Tiny initial host buffers, so every render tests buffer growth |
| `-Droc=<path>` | `tools/roc/roc` | Roc compiler |
| `-De2e-port=<port>` | `8787` | Joy dev server port for `zig build e2e` |
| `-De2e-shp-port=<port>` | `8788` | Shpadoinkle dev server port |
| `-Dshp-release` | off | Build the Shpadoinkle examples with the release host and no render law check (the browser tests need the check build) |
| `-Dversion=<v>` | `0.0.1` | Version of `zig build release` |
| `-Drelease-url=<url>` | GitHub release of the version | Base URL that the release bundles will be downloaded from |

## Shpadoinkle block platform

`shpadoinkle/` is a Roc platform for Shpadoinkle apps. The view is a value, `view : View(Model)`, built one time. Holes such as `text_of(|m| m.name)` read the model, and handlers such as `on_click(|m| ...)` are `Model -> Model`. After a handler, the Zig host calls only the holes of the scopes the write can reach and writes only the DOM nodes that changed, as in Solid and Svelte 5. There is no virtual DOM diff.

`examples/counter.roc`, the smallest app:

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	core: "../../core/main.roc",
	html: "../../html/main.roc",
}

import html.Html exposing [attr, el, on_click, text, text_of]
import core.View
import core.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { count: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "increment"), on_click(|m| { count: m.count + 1 })], [text("+")]),
			text_of(|m| m.count.to_str()),
			el("button", [attr("id", "decrement"), on_click(|m| { count: m.count - 1 })], [text("-")]),
		],
	)
```

| Command | Result |
|---|---|
| `tools/zig/zig build apps` | Builds `examples/` into `build/<opt>/` |
| `node platforms/shpadoinkle/www/serve.mjs 8788 speed` | Dev server, run from the repo root. Then open <http://localhost:8788/counter/> |
| `tools/zig/zig build e2e-shp` | The Shpadoinkle browser suite. Each test checks the render law (live DOM equals `View.render(view, model)`) |

### Shared state

State that many components use lives in the `shared` field of the model. A composable is a module with a state type, actions and views typed on any model or part with its field in `shared`; components import it, and no parent passes it down (as Vue 3 composables). `Html.focus_shared` and `Html.each_shared` mount a component whose part is `Html.Shared(Local, Shared)`: its own state and the shared state. An `each_shared` list refreshes all its items when the shared state changes, after any write. Guide: [docs/SHPADOINKLE_SHARED_STATE.md](docs/SHPADOINKLE_SHARED_STATE.md). Example: `examples/shared/` (composables `Auth.roc` and `Cart.roc`).

### Tasks

A handler can start an `Io` task: direct-style code that waits in place (JSPI, `WebAssembly.Suspending`) and changes the model with `io.write!`. `Html` has the same task handlers as the desktop's `Dvui`, with the same types, so the code ports unchanged ([docs/dvui/CONCEPTS.md](docs/dvui/CONCEPTS.md) explains tasks; [docs/gpu/DESIGN.md](docs/gpu/DESIGN.md) 5.1 and 5.2 give the rules):

| Handler | Meaning |
|---|---|
| `on_click_run(pending, task!)` | A click writes `pending` at once, then starts `task!`, owned by the element's block (canceled when its `show` hides or its item is removed) |
| `on_click_latest(key, pending, task!)` | The same, and a new click cancels the running task under `key` first |
| `on_input_latest(key, pending, task!)` | Each input writes `pending` with the value and restarts the task: search as you type. An older response never overwrites a newer one |
| `on_submit_run(pending, task!)` | The submit of a `form` (no page load), with the value of its first text field |
| `task(name, task!)`, `task_of(key, task!)`, `load(key, lens, load!)` | View nodes: a task that runs while the node is mounted, one restarted when `key(model)` changes, a `Remote` kept loaded |

```roc
search! : Str, Io(Model) => Try({}, [Canceled])
search! = |q, io| {
	hits =
		match io.get_text!("/search?q=${q}") {
			Ok(body) => body
			Err(Canceled) => return Err(Canceled)
			Err(_) => "error"
		}
	io.write!(|m| { ..m, hits })
	Ok({})
}

el("input", [on_input_latest("search", |q, m| { ..m, query: q, hits: "searching..." }, search!)], [])
```

A wait (`request!`, `get_text!`, `sleep!`, `yield!`, `when!`) gives `Err(Canceled)` once the task is canceled, and the runtime aborts its fetch or timer; a canceled task's writes are dropped. `io.defer!` writes apply when the task ends, however it ends. A task that ends with another error is reported in `app.taskErrors`, `app.taskFailures` (with the task path) and the console. Stdin, files and processes are desktop-only (status 3). Example: `examples/search.roc`.

`pf.Task` (structured concurrency) and `pf.WebSocket` have the desktop's API, so task code that uses them compiles for both platforms:

```roc
import pf.Task
import pf.WebSocket

# Three requests at once; the first error cancels the others.
parts = Task.all!(io, [|c| c.get_text!("/a"), |c| c.get_text!("/b"), |c| c.get_text!("/c")])?

# A connection for the life of a scope: it closes when the scope returns.
Task.scope!(io, |s| {
	opened = WebSocket.connect!(s, { url: "/ws/chat" })?
	_ = opened.conn.send!(Text("hello"))
	opened.conn.receive!()
})
```

`spawn!`/`await!`, `all!`, `race!`, `timeout!` and `scope!` run children as JSPI tasks owned by the current scope: a scope ends by canceling the children that still run, waiting for them, closing its WebSockets and applying its defers. The browser's WebSocket has no Ping or Pong (`ping!`/`pong!` give `Network(...)`), accepts only close codes 1000 and 3000 to 4999 (a scope end closes with 1000 "scope ended"), sends no extra headers, and resolves a relative URL against the page. Examples: `examples/structured.roc`, `examples/sockets.roc`, `examples/chat.roc` (the task code of `examples/dvui/chat.roc`, unchanged).

Examples: `counter`, `todomvc/`, `shared/` (shared state with composables), `jsbench` (js-framework-benchmark), effects (`fetch`, `time`, `debounce`, `keyboard`, `ports`, `navigation`, `modal`, `upload`), `subs`, `hydrate/` (server render plus hydration), `search` (`Io` task handlers), `structured` (`pf.Task`), `sockets` and `chat` (`pf.WebSocket`), `await` (experimental JSPI tasks with `Await`).

## Release

`tools/zig/zig build release` builds the hosts, then `scripts/release.sh` writes to `dist/<version>/`:

| File | Content |
|---|---|
| `<hash>.tar.zst` (6 files) | `shpadoinkle`, `shpadoinkle-html`, `shpadoinkle-signals` (the platform with the release host), `shpadoinkle-signals-check` (the platform with the check host and the render law check), and `shpadoinkle-signals-gates` and `shpadoinkle-signals-gates-check` (the same two with the gate engine of `Html.each_eq` and `focus_eq` in the host; the other two refresh a gated scope as an ungated one, and the engine costs about 2.5 KB). `urls.txt` says which is which |
| `urls.txt` | One line per bundle: release name, then URL |
| `header.roc` | An app header with the release platform and both packages |
| `runtime.js` | The browser runtime. The same file is in every platform bundle, in `www/` |

A bundle file name is the hash of its content (Roc checks it), so the release names are only in `urls.txt`. `shpadoinkle-html` and the platforms hold the URL of `shpadoinkle`. So the script bundles `shpadoinkle` first and puts its URL in the others. `roc bundle` downloads the URL dependencies of a package to check them, so the script serves `dist/<version>/` on a local port (8799, or `RELEASE_PORT`) while it runs, and Roc then finds `shpadoinkle` in its cache by hash. Upload all files of `dist/<version>/` to the release URL (default `https://github.com/Karakatiza666/roc-shpadoinkle/releases/download/<version>`).

To use a release in an app:

```roc
app [Model, init!, view] {
	pf: platform "<shpadoinkle-signals URL>",   # or shpadoinkle-signals-check while developing
	core: "<shpadoinkle URL>",
	html: "<shpadoinkle-html URL>",
}

import html.Html exposing [el, text, text_of, on_click]
import core.View
import core.Ctx
```

```sh
roc build --opt=speed --target=wasm32 --wasm-memory=0 --wasm-stack-size=1048576 --output=www/app.wasm app.roc
```

`www/index.html` imports `runtime.js` and calls `mount({ wasm: './app.wasm', root, flags: '', check })`, as `platforms/shpadoinkle/www/index.html` does. Set `check: true` only with the check platform.

## Run an app

```sh
tools/zig/zig build apps
node platforms/shpadoinkle/www/serve.mjs 8788 speed    # from the repo root
```

Then open <http://localhost:8788/counter/> or any other example by name.

## Add an app

1. Create `examples/<name>.roc`, or `examples/<name>/app.roc` with optional modules next to it. Copy the header from `examples/counter.roc` (one more `../` in a directory).
2. Optional: `examples/<name>/www/index.html` (else the dev server uses `platforms/shpadoinkle/www/index.html`), and a browser test `tests/e2e/<name>_test.roc` or `examples/<name>/tests/*_test.roc`.

`zig build` finds new apps without a change to `build.zig`.
