# roc-shpadoinkle

The [Shpadoinkle](https://shpadoinkle.org/concepts) UI model in [Roc](https://roc-lang.org) for the browser. A view is a pure function of one model, and an event handler is a continuation (`Model -> Model`). There is no `Msg` type and no `update` function to write.

The design, including the plan for signal-style reactivity, is in [docs/ROC_SHPADOINKLE_WITH_SIGNALS.md](docs/ROC_SHPADOINKLE_WITH_SIGNALS.md).

## Layout

| Path | Content |
|---|---|
| `package/` | The Shpadoinkle Roc package: `Cont` (continuation, `run`, `lift`, `lift_html`) |
| `platform/` | Fork of the [Joy](https://github.com/niclas-ahden/joy) platform with its host ported to Zig (see `platform/UPSTREAM.md`) |
| `apps/` | Apps on the local platform and package. One directory per app: `app.roc`, `www/`, optional `check.mjs` |
| `experiments/` | Design prototypes: Stage 2 platform contract, Stage 3 signals simulation |
| `scripts/` | `fetch-tools.sh` (toolchain), `roc-build-app.sh` (used by the build) |
| `build.zig` | Builds the host, the apps, and runs the tests |

## Setup

Requirements: Linux (x86_64 or arm64), `curl`, `python3`, Node 22 or later. `npm` for the browser suite only.

```sh
scripts/fetch-tools.sh    # Zig 0.17.0, Roc nightly 2026-10-11, Playwright 1.64.0 and Chromium into tools/
```

## Build and test

| Command | Result |
|---|---|
| `tools/zig/zig build` | Host into `platform/platform/targets/wasm32/host.wasm` |
| `tools/zig/zig build apps` | Every app to wasm: Joy examples and test apps into `platform/build/<opt>/`, `apps/<name>/www/app.wasm` |
| `tools/zig/zig build test` | Roc expects (platform, package), platform harnesses, app harnesses |
| `tools/zig/zig build e2e` | Platform browser suite: `platform/tests/e2e/` and `platform/examples/todomvc/tests/` in headless Chromium (about 2 minutes) |

| Option | Default | Effect |
|---|---|---|
| `-Dopt=speed\|size\|dev` | `speed` | Roc optimization level for apps |
| `-Dsmall-buffers` | off | Tiny initial host buffers, so every render tests buffer growth |
| `-Droc=<path>` | `tools/roc/roc` | Roc compiler |
| `-De2e-port=<port>` | `8787` | Dev server port for `zig build e2e` |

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
