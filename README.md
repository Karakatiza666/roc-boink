# roc-shpadoinkle

The [Shpadoinkle](https://shpadoinkle.org/concepts) UI model in [Roc](https://roc-lang.org) for the browser. A view is a pure function of one model, and an event handler is a continuation (`Model -> Model`). There is no `Msg` type and no `update` function to write.

Two ways to run it: as a library on the Joy platform (`Cont`), and on the Shpadoinkle block platform (`shpadoinkle/`), which updates only the DOM nodes that changed. The design is in [docs/ROC_SHPADOINKLE_WITH_SIGNALS.md](docs/ROC_SHPADOINKLE_WITH_SIGNALS.md).

## Layout

| Path | Content |
|---|---|
| `package/` | The Shpadoinkle Roc package: `Html` (view, combinators, lenses, static render), `Ctx` (typed effects), `TestHost` (pure test backend), `Await` (experimental tasks), `Cont` (continuation on Joy) |
| `shpadoinkle/` | The Shpadoinkle block platform: Zig host, `runtime.js`, examples and browser tests |
| `hostlib/` | Host code shared by both Zig hosts |
| `platform/` | Fork of the [Joy](https://github.com/niclas-ahden/joy) platform with its host ported to Zig (see `platform/UPSTREAM.md`) |
| `apps/` | Apps on the local platform and package. One directory per app: `app.roc`, `www/`, optional `check.mjs` |
| `experiments/` | Design prototypes (superseded by `package/` and `shpadoinkle/`) |
| `scripts/` | `fetch-tools.sh` (toolchain), `roc-build-app.sh`, `e2e.sh`, `e2e-shp.sh`, `bench.sh`, `prerender.mjs` (used by the build) |
| `build.zig` | Builds both hosts, the apps, and runs the tests |

## Setup

Requirements: Linux (x86_64 or arm64), `curl`, `python3`, Node 22 or later. `npm` for the browser suite only.

```sh
scripts/fetch-tools.sh    # Zig 0.17.0, Roc nightly 2026-10-11, Playwright 1.64.0 and Chromium into tools/
```

## Build and test

| Command | Result |
|---|---|
| `tools/zig/zig build` | Joy host into `platform/platform/targets/wasm32/host.wasm`, block hosts into `shpadoinkle/platform/targets/` |
| `tools/zig/zig build apps` | Every app to wasm: Joy examples and test apps into `platform/build/<opt>/`, block examples into `shpadoinkle/build/<opt>/`, `apps/<name>/www/app.wasm` |
| `tools/zig/zig build test` | Roc expects (Joy platform, package, block platform), Zig unit tests, platform harnesses, app harnesses |
| `tools/zig/zig build e2e` | Both browser suites in headless Chromium, one after the other: Joy (`platform/tests/e2e/`, `platform/examples/todomvc/tests/`), then Shpadoinkle |
| `tools/zig/zig build e2e-shp` | Only the Shpadoinkle browser suite |
| `tools/zig/zig build bench` | js-framework-benchmark operations on both hosts. Same ports as `e2e`: do not run both at once |

| Option | Default | Effect |
|---|---|---|
| `-Dopt=speed\|size\|dev` | `speed` | Roc optimization level for apps |
| `-Dsmall-buffers` | off | Tiny initial host buffers, so every render tests buffer growth |
| `-Droc=<path>` | `tools/roc/roc` | Roc compiler |
| `-De2e-port=<port>` | `8787` | Joy dev server port for `zig build e2e` |
| `-De2e-shp-port=<port>` | `8788` | Shpadoinkle dev server port |
| `-Dshp-release` | off | Build the Shpadoinkle examples with the release host and no render law check (the browser tests need the check build) |

## Shpadoinkle block platform

`shpadoinkle/` is a Roc platform for Shpadoinkle apps. The view is a value, `view : Html(Model)`, built one time. Holes such as `text_of(|m| m.name)` read the model, and handlers such as `on_click(|m| ...)` are `Model -> Model`. After a handler, the Zig host calls only the holes of the scopes the write can reach and writes only the DOM nodes that changed, as in Solid and Svelte 5. There is no virtual DOM diff.

`shpadoinkle/examples/counter.roc`, the smallest app:

```roc
app [Model, init!, view] {
	pf: platform "../platform/main.roc",
	shp: "../../package/core.roc",
}

import shp.Html exposing [attr, el, on_click, text, text_of]
import shp.Ctx

Model : { count : I64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { count: 0 }

view : Html(Model)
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
| `tools/zig/zig build apps` | Builds `shpadoinkle/examples/` into `shpadoinkle/build/<opt>/` |
| `node shpadoinkle/www/serve.mjs 8788 speed` | Dev server, run from the repo root. Then open <http://localhost:8788/counter/> |
| `tools/zig/zig build e2e-shp` | The Shpadoinkle browser suite. Each test checks the render law (live DOM equals `Html.render(view, model)`) |

Examples: `counter`, `todomvc/`, `jsbench` (js-framework-benchmark), effects (`fetch`, `time`, `debounce`, `keyboard`, `ports`, `navigation`, `modal`, `upload`), `subs`, `hydrate/` (server render plus hydration), `await` (experimental JSPI tasks).

## Run an app

```sh
tools/zig/zig build apps
python3 -m http.server 8000    # from the repo root
```

Then open <http://localhost:8000/apps/calculator/www/>.

## Add an app

1. Create `apps/<name>/app.roc`. Copy the header from `apps/calculator/app.roc`.
2. Create `apps/<name>/www/index.html`. Copy it from `apps/calculator/www/`.
3. Optional: add `apps/<name>/check.mjs`, a Node harness on `platform/tests/fakedom.mjs`.

`zig build` finds new apps without a change to `build.zig`.
