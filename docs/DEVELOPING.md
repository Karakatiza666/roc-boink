# Developing Boink

How the repository is laid out, how to build and test it, how the platforms and the engine fit together, and how a release is made. For using Boink to write an app, start with the [README](../README.md), the [tutorial](../tutorial/README.md) and the [guide](GUIDE.md).

## Contents

- [The layers](#the-layers)
- [Layout](#layout)
- [Setup](#setup)
- [Build and test](#build-and-test)
- [Boink block platform](#boink-block-platform)
- [Precompiled hole tracking](#precompiled-hole-tracking)
- [One engine, many targets](#one-engine-many-targets)
- [js-framework-benchmark](#js-framework-benchmark)
- [boink new](#boink-new)
- [Release bundles and using them](#release-bundles-and-using-them)
- [Run an app](#run-an-app)
- [Add an app](#add-an-app)
- Capped jobs and the peaks of the ci steps: [README, Capped jobs](../README.md#capped-jobs)

## The layers

The [Shpadoinkle](https://shpadoinkle.org/concepts) UI model in [Roc](https://roc-lang.org) for the browser. A view is a pure function of one model, and an event handler is a continuation (`Model -> Model`). There is no `Msg` type and no `update` function to write.

It runs on the Boink block platform (`platforms/web/`), which updates only the DOM nodes that changed.

For native desktop apps there is the Blitz platform (`platforms/blitz`), which takes the same HTML views and CSS: [docs/RECIPES.md](RECIPES.md#5-desktop-on-blitz), recipe 5. The DVUI platform (native Linux apps, a GPU UI drawn with DVUI: [docs/dvui/README.md](dvui/README.md)) has had bug fixes only since 2026-11-21 (no new features; Blitz supersedes it, and [docs/gpu/DVUI-FROZEN.md](gpu/DVUI-FROZEN.md) lists what was left to do). The design is in [docs/BOINK_SIGNALS.md](BOINK_SIGNALS.md), and the layers in [docs/BOINK_LAYERS_AND_TEMPLATES.md](BOINK_LAYERS_AND_TEMPLATES.md).


The block platform has three layers, each its own Roc package:

| Layer | Directory | Release name | Header alias | Content |
|---|---|---|---|---|
| 1, block runtime | `platforms/web/` | `roc-boink-web` | `pf` | Template lowering, hosted effects, the Zig host (`targets/wasm32/host.wasm`), `www/runtime.js` |
| 2, core | `packages/core/` | `roc-boink-core` | `core` | `View` (the view IR and its static render), `Lift` and `Lens` (typed lifting), `Ctx` and `Await` (effects), `Out`, `Attr`, `TestHost` (pure test backend) |
| 3, HTML frontend | `packages/html/` | `roc-boink-html` | `html` | `Html`: `el`, `text_of`, `on_click`, `each`, `focus`, subscriptions |

The platform and `html` depend on `core`. An app depends on all three, with the same `core` path or URL, so all of them see one nominal `View` type. The release name is the name of a bundle in a release (`urls.txt`, `CHANGELOG.md`); the header alias is the short name an app header gives it (Roc aliases cannot contain `-`).

Ways to deploy an app with these layers (SPA, a SPA served by basic-webserver, SSR with hydration, desktop with Blitz or DVUI, macOS, tests): [docs/RECIPES.md](RECIPES.md).

The steps of a release (bundles, platforms, boink archives, tag, GitHub release, checks): [docs/RELEASING.md](RELEASING.md).

## Layout

| Path | Content |
|---|---|
| `platforms/web/` | Layer 1, the block platform: `main.roc`, `Template.roc`, `Host.roc`, the Zig host (`host/`), `www/` (`runtime.js`, dev server), `law/` (render law check on and off) |
| `packages/core/` | Layer 2 package: `View`, `Lift`, `Lens`, `Ctx`, `Await`, `Out`, `Attr`, `TestHost` |
| `packages/html/` | Layer 3 package: `Html` |
| `packages/markdown/` | Markdown package: `Md.parse` (CommonMark and GFM tables to a plain tree); its parser is the one of `plugins/markdown` |
| `examples/` | Apps on the block platform. A file (`counter.roc`) or a directory with `app.roc`, optional `www/` and `tests/` (`todomvc/`, `shared/`) |
| `tests/unit/` | Expects that need both packages (TestHost checks of `Html` views, TodoMVC, shared state). Not released |
| `tests/e2e/` | Browser tests of the examples (`run.roc`, `Browser.roc`, `*_test.roc`) |
| `hostlib/` | Host code of the block host, and the engine the hosts share (`hostlib/engine/`). See [hostlib/README.md](../hostlib/README.md) |
| `experiments/` | Design prototypes |
| `licenses/` | Licences of code taken from other projects: [Joy](../licenses/joy/README.md) |
| `scripts/` | `fetch-tools.sh` (toolchain), `roc-build-app.sh`, `e2e-web.sh`, `bench.sh`, `prerender.mjs` (used by the build), `release.sh` (release bundles), `release-platforms.sh` (the desktop platforms as URL platform bundles), `release-apps.sh` (apps on the bundles alone) |
| `build.zig` | Builds the hosts, the apps, and runs the tests |

## Setup

Requirements: Linux (x86_64 or arm64), `curl`, `python3` with PyYAML (`sudo apt install python3-yaml`), Node 22 or later. `npm` for the browser suite only. `xvfb`, `weston`, `bubblewrap`, `dbus-daemon` and `mesa-vulkan-drivers` (`sudo apt install xvfb weston bubblewrap dbus-daemon mesa-vulkan-drivers`) for the Blitz platform's window checks (`blitz-window`, `blitz-windows`, `blitz-dev-window`, `blitz-a11y`, `blitz-wayland`, `blitz-window-wayland`, `blitz-windows-wayland`, `blitz-dev-window-wayland`, and the window check of `blitz-release-smoke`): they run on a hidden display (`scripts/hidden-display.sh`: a bubblewrap sandbox with software Vulkan and Xvfb, or for `blitz-wayland` and the steps that end in `-wayland` weston, a Wayland compositor that runs without a screen, with no X server in the sandbox), so no window opens on yours; without one of these the steps are skipped (without `weston`, the four Wayland steps; without `xvfb`, the other four, and the window check of `blitz-release-smoke`, whose output and pass note then say `skipped (not passed)` and why). `blitz-a11y` and the Wayland steps also need `at-spi2-core` and `gir1.2-atspi-2.0`. Each window step names the windowing system of every window it opened, and fails when one is not on its own (X11 or Wayland). On Wayland two checks cannot run, and the pass note of `blitz-window-wayland` names them: Enter on a link (weston's headless backend has no keyboard) and a window closed while openers run (only the compositor closes a window); both run on X11.

```sh
scripts/fetch-tools.sh    # Zig 0.17.0, Roc nightly 2026-12-16-0107675 (from .roc-version), Playwright 1.64.0 and Chromium into tools/
```

## Build and test

| Command | Result |
|---|---|
| `tools/zig/zig build` | The web hosts into `platforms/web/targets/` |
| `tools/zig/zig build web-apps` | Every app of `examples/` to wasm, into `build/<opt>/` |
| `tools/zig/zig build test` | Roc expects (packages, block platform), Zig unit tests, keep-test, the TestHost programs, the allocator tests (`tests/alloc/`, through the wasm driver `hostlib/test/alloc_driver.zig`) |
| `tools/zig/zig build test-roc`, `test-roc-host`, `test-native`, `test-node`, `e2e-native` | The parts of `test`, one CI step each: the roc expects; the expects of `tests/unit/TestHostTests.roc` alone (a heavy job of its own); spec-native, the scripted task tests, the Zig unit tests and the allocator tests; keep-test (the web platform's keep in Node); the TestHost programs of `tests/native` (await blocks, the await swap test, task logic; no browser) against their `.expected` goldens |
| `tools/zig/zig build e2e-web` | The Boink browser suite in headless Chromium |
| `tools/zig/zig build e2e-web-1` .. `e2e-web-7` | The seven parts of the Boink browser suite (`tests/e2e/parts.txt`, one CI step each). A new test needs a line there |
| `scripts/react.sh check`, `update` | The counts of the specs' `expect-react` checkpoints against their records, `DIR/NAME.react` beside each spec (`docs/BOINK_SPECS.md` 17.5). Every spec gate ends with `check`, which prints one line per changed count. A change that moves a count runs `update`, which writes the record and prints the changes, and commits the record in the same commit |
| `tools/zig/zig build bench` | js-framework-benchmark operations on the block host. Same port as `e2e-web`: do not run both at once |
| `tools/zig/zig build release` | Bundles `roc-boink-core` (`packages/core`), `roc-boink-html` (`packages/html`), `roc-boink-html-widgets` (`packages/ui`) and `roc-boink-web` (the web platform: one bundle with the release, check and dev platforms) into `dist/<version>/` (see [Release](#release-bundles-and-using-them)) |
| `tools/zig/zig build release-apps` | Bundles a release into `.tmp/release-apps/dist`, then builds apps that use only its bundles (a hand-written SPA, a template SPA, SSR with hydration) and runs them in headless Chromium |

The markdown tests of `test-roc` get the CommonMark spec (https://spec.commonmark.org/0.31.2/spec.json, sha256 checked) on their first run and keep it in `.tmp/commonmark`, so they need network access once for each new checkout.

| Option | Default | Effect |
|---|---|---|
| `-Dopt=speed\|size\|dev` | `speed` | Roc optimization level for apps |
| `-Dsmall-buffers` | off | Tiny initial host buffers, so every render tests buffer growth |
| `-Droc=<path>` | `tools/roc/roc` | Roc compiler |
| `-De2e-web-port=<port>` | `8788` | Boink dev server port |
| `-Dboink-release` | off | Build the Boink examples with the release host and no render law check (the browser tests need the check build) |
| `-Dversion=<v>` | `0.0.1` | Version of `zig build release` |
| `-Drelease-url=<url>` | `https://github.com/Karakatiza666/roc-boink/releases/download/<version>` | Base URL that the release bundles will be downloaded from |
| `-Drelease-out=<dir>` | `dist/<version>` | Output directory of `zig build release`. A release that is there is replaced |

From a desktop session, start the browser suites and `scripts/ci.sh` with `env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS` before the command, so that no test reaches your display or your session bus. As a second guard, every launcher of headless Chromium in the repo also drops these three variables, and `XAUTHORITY` and `SSH_AUTH_SOCK`, from the browser's environment itself: the node scripts through `scripts/browser-env.mjs`, and the Roc tests that use roc-playwright (`tests/e2e/Browser.roc`, `examples/todomvc/tests/TodoPage.roc`, `tests/spec/web.roc`, `tests/release/apps_test.roc`) from the Playwright driver's. The ci step `browser-env` (`tests/browser-env/run.sh`) checks each launcher against a fake browser.

Each build and test job runs capped; the tiers, the slots and the measured peak of each job are in [README, Capped jobs](../README.md#capped-jobs).

## Boink block platform

`platforms/web/` is the Roc platform for Boink apps on the web. The view is a value, `view : View(Model)`, built one time. Holes such as `text_of(|m| m.name)` read the model, and handlers such as `on_click(|m| ...)` are `Model -> Model`. After a handler, the Zig host calls only the holes of the scopes the write can reach and writes only the DOM nodes that changed, as in Solid and Svelte 5. There is no virtual DOM diff.

`examples/counter/app.roc`, the smallest app:

```roc
app [Model, main] {
	pf: platform "../platforms/web/main.roc",
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text, text_of]
import core.View
import core.Ctx

Model : { count : I64 }

main = App.{ init!, view }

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

Every platform takes this shape, `main : App(Model)` (core's `App`): the web, Blitz, DVUI and macOS platforms, and the test-only spec platform. `App` has `init!` and `view`, and the optional fields `ops` (a template app's op list, which boink generates), `keep` (the model kept over a rebuild in dev mode) and `dev` (written by `boink dev` only). A platform reads an optional field with `main.?ops`, and the compiler drops the code of a field the app does not give. DVUI lowers `view` (its dev build draws from `ops` and reads `keep`); macOS draws from `ops` and reads `keep` and `dev` in a dev build. `scripts/migrate-app-main.py FILE...` rewrites an old header `app [Model, init!, view(, ops)(, keep)]` to this form. Per platform: [docs/BUILD_FLAVORS.md](BUILD_FLAVORS.md).

`examples/counter/app.roc` names only `core` and `html`, so it builds under the release URLs as it is, once its three header paths are the URLs of `header.roc`. The examples and test pages that name a package no release holds build in a checkout only: `examples/ssr` (`site`, the local `examples/ssr/lib`), `examples/plugin_tpl` and `examples/docs_md` (`plugin`, `md`), and the test pages that import `spec`.

| Command | Result |
|---|---|
| `tools/zig/zig build web-apps` | Builds `examples/` into `build/<opt>/` |
| `node platforms/web/www/serve.mjs 8788 speed` | Dev server, run from the repo root. Then open <http://localhost:8788/counter/> |
| `tools/zig/zig build e2e-web` | The Boink browser suite. Each test checks the render law (live DOM equals `View.render(view, model)`) |

## Precompiled hole tracking

Precompiled hole tracking is the reactivity model of Boink. It replaces signals. A hole is a dynamic part of a template.

Definition: a handler's write is known by the places it can touch (its lens scope, and the labels that the boink template compiler derives), and only the holes that can read those places are called again; there are no signal objects.

Precompiled hole tracking gets its knowledge in three stages ([hostlib/engine/README.md](../hostlib/engine/README.md#three-stages) has the detail):

| Stage | When | What it makes |
|---|---|---|
| 1. Build | The `boink` compiler and the Roc type checker run | Read and write sets of model paths (labels), and lens scopes from the types |
| 2. Template load | One time, when a template loads | One bit for each read path, and a mask of read bits for each write set |
| 3. Run time | Each event | The mask of the handler, then one top-down pass that skips each hole whose bits do not match |

Svelte 3 and 4 also use dirty bits, but they set them when an assignment runs (`$$invalidate`). Boink knows the mask before the handler runs, from its write set.

Signals track reads at run time. Precompiled hole tracking tracks writes by place, mostly at compile time. A place is a dotted path of field names, such as `todos` or `settings.theme` ([docs/BOINK_WRITES.md](BOINK_WRITES.md) 3.1, "Labels are names of places").

| Part | How | Source |
|---|---|---|
| State | One model value. A handler is `s -> s`, lifted by a lens, and writes in place | [docs/BOINK_SIGNALS.md](BOINK_SIGNALS.md) 2 |
| Write origin | The handler's block and the lens types bound the write. The origin, its descendants and its ancestors refresh; other items of the same `each` do not | BOINK_SIGNALS 4.6 |
| Narrowing | The `keeps_items` hint, labels with static read and write sets from boink (gates with `==` on the model before the write: DVUI only) | BOINK_SIGNALS 4.6; BOINK_WRITES 3.1, 3.3 |
| Refresh | One top-down pass: call the dirty holes, compare with the cell, write only the changed cells. Keyed lists by LIS | `hostlib/engine/engine.zig:1` to `12` |
| No glitches | One top-down pass, so no diamond problem and no scheduler (inferred from the design) | `hostlib/engine/engine.zig:1473` |

| Model | Examples | Who knows the dependencies | When | Unit of update |
|---|---|---|---|---|
| Signals | Solid, Svelte 5, Leptos | the runtime, from the reads of each signal | run time | one binding per signal |
| Compile-time dirty bits | Svelte 3 and 4 | the compiler, from assignments | compile time | the expressions of a component that read a dirty variable |
| Re-render and diff | Elm, React | nobody: a diff finds the changes | run time | a subtree of components, then a virtual DOM diff |
| Precompiled hole tracking | Boink | the lens types and boink (read and write sets) | compile time, and view build for lens scopes | one hole (cell), one keyed item |

For views, precompiled hole tracking gives the same update granularity as signals. It is not a general reactivity library:

| Limit | Status |
|---|---|
| Dependencies are static (boink read sets or lens scopes). Roc has no macros, so nothing records reads at run time | real limit |
| No free-standing cells: one model | by design |
| `computed`: a derived value that the engine caches and compares | engine built (K1, `5eec6e2`: the derive op, [examples/derived/app.roc](../examples/derived/app.roc)). The constructors `View.computed` and `Html.computed` are step K2, not built ([docs/BOINK_CONSOLIDATE.md:224](BOINK_CONSOLIDATE.md)) |
| No `effect` outside the view. An effect is a keyed task node in the view (`View.effect`, `Html.effect`). Dirty state belongs to mounted template blocks | by design. In a template, `<boink:effect>` and a handler give a task its writers with `ctx.at(...)`, one write set for each place (step X2, [docs/TEMPLATES_DESIGN.md](TEMPLATES_DESIGN.md) 4.8) |

### Why it works

If you know signals: think of it as signals whose dependency graph is computed at compile time.

Compile-time reactivity with a dirty bitmask is not new. Svelte 3 did it: one bit for each component variable, set by the compiler where it sees an assignment. The `u64` mask of a Boink hole is the same idea.

Svelte 3 hit a wall. JavaScript is mutable and has aliasing. The compiler cannot see a write inside a function in another module, or a write through an object reference. Svelte 5 went back to signals at run time (runes).

Boink closes that gap with five parts. Each part gives one piece:

| Part | What it gives |
|---|---|
| Pure handlers (`s -> s`) | A handler changes only what it returns. There are no hidden writes |
| Lens lifting | A part's handler can only return a new value for its own place. So that place is a static upper bound on what the handler writes, even when its code is opaque. Svelte 3 did not have this |
| One model, with labels on places | Holes name their reads and handlers name their writes in the same terms, so the compiler can match them. Elm and Haskell's Shpadoinkle had purity and lenses, but they used a virtual DOM and did not name places |
| Immutable values | The engine compares the old and new value of a hole cheaply. A write set that is too wide costs a comparison, never a wrong result |
| Reference counting with in-place update (Roc) | `s -> s` does not copy a model that has one owner. In most languages, the immutable root model is the expensive part |

No single part explains it. Svelte 3 had compile-time tracking without the guarantees that make it safe. Elm and Shpadoinkle had the guarantees, but did not use them to drive updates. Roc makes the guarantees cheap.

| Limit | Note |
|---|---|
| An opaque `model = f(model)` | It writes "all" |
| Branches inside a handler | The write set is the union of the branches. Write reports at run time can narrow it (planned, [docs/BOINK_RUN_WRITES.md:11](BOINK_RUN_WRITES.md)) |
| Precision | An upper bound plus an equality check. Signals give exact precision at run time |

Details, the update rule and the flow of one write: [hostlib/engine/README.md](../hostlib/engine/README.md).

## One engine, many targets

Every host uses one engine (`hostlib/engine/`) and one core package. A new frontend or platform writes only an adapter.

| Part | Lines | Used by |
|---|---|---|
| `hostlib/engine/` (engine, template compiler, keyed reconcile, LIS; no tests) | 3,367 Zig | every host |
| `packages/core/` | 3,747 Roc | every host |
| Web adapter (`platforms/web/host/`, `platforms/web/www/runtime.js`) | 3,432 Zig, 1,595 JS | web |
| Blitz adapter (`platforms/blitz/engine/`) | 2,633 Zig | Blitz |
| DVUI adapter (`platforms/dvui/host/engine/`) | 499 Zig | DVUI |

| A new target gets | A new target writes |
|---|---|
| Templates compiled one time (`.html` or `.tree` output) | A comptime host type `H` (`hostlib/engine/engine.zig:14` to `44`) |
| Precompiled hole tracking, keyed reconcile, gates, handler modes | An applier of the op stream to native nodes |
| Subscriptions and tasks bound to blocks | Event routing |
| Handles with a generation: late replies to removed blocks are dropped | Effects (the largest part) |
| Debug checks of the conventions | A vocabulary package and a template schema |
| One meaning on all targets: `View.render` and `TestHost` are the reference | |

Estimates for macOS (AppKit), from [docs/TEMPLATE_TARGETS.md](TEMPLATE_TARGETS.md) 1.4: Swift applier 400 to 700 lines, Zig adapter 300 to 600, ABI glue 500 to 1,000, effects 1,000 to 3,000. Limits: the engine works on a node tree with string attributes, so a canvas or game target with no tree does not fit; Roc runs on the main thread only. Steps and the `H` interface: [hostlib/engine/README.md](../hostlib/engine/README.md).

## js-framework-benchmark

`perf/jfb/boink-keyed/` is a keyed entry for [js-framework-benchmark](https://github.com/krausest/js-framework-benchmark) (jfb): the template app `examples/jsbench_tpl`, as a release build at `--opt=speed`. Every run is local, with the harness at the pinned commit `0f4e789`. A smaller number is better.

<!-- jfb-table:begin -->
| Result | boink | vanillajs | elm | leptos | solid | react-hooks |
|---|---:|---:|---:|---:|---:|---:|
| CPU: the geometric mean of the 9 times (ms) | 46.1 | 38.4 | 54.1 | 43.7 | 43.6 | 61.7 |
| CPU: the slowdown, that mean against the mean of the fastest time of each benchmark | 1.22 | 1.02 | 1.43 | 1.16 | 1.15 | 1.63 |
| Memory: the geometric mean of the 3 results (MB) | 3.29 | 0.90 | 1.34 | 3.54 | 1.08 | 2.19 |
| Size: the compressed page (kB) | 57.8 | 2.5 | 10.4 | 48.8 | 4.5 | 51.4 |

Conditions: the run of 2026-12-06 at commit 1d1ae377, on one machine (AMD Ryzen AI 9 HX 370 w/ Radeon 890M (x64)), in Google Chrome for Testing 149.0.7827.55 (headless), in one session.
<!-- jfb-table:end -->

The full results, the conditions and the steps to record a run: [perf/jfb/README.md](../perf/jfb/README.md).

## boink new

`boink new` makes a counter app from the template `templates/new/<platform>/` (the quickstart is in the [README](../README.md#quickstart)):

```sh
boink new my-app                     # a web app; then: cd my-app && boink dev app.roc
boink new my-app --platform blitz    # then: cd my-app && boink dev app.roc
boink new my-app --routes            # a routed web app: routes/ with a layout, a page, about and a not-found page
boink new my-app --routes --platform blitz   # the same routes on Blitz; then: cd my-app && boink dev app.roc
boink new my-app --platform=android  # an Android app; then build its APK (below)
```

`boink dev` (build, watch, a markup change with no build, the model kept over a build) runs on the web, Blitz, macOS and DVUI platforms, from the release bundles with only `roc` and `boink`. On macOS the window keeps its place over a build.

| Flag | Meaning |
|---|---|
| `--platform=NAME` | The platform of the app: `web` (the default), `blitz`, `dvui`, `macos` or `android`. The names are the directories of `templates/new/`. |
| `--routes` | A routed app on the web (the default) or Blitz (`--platform=blitz`); the other platforms give an error that names them (DVUI and macOS have no `<a href>` links: a routed app there navigates with `Router.push!`). `routes/Layout.boink`, `routes/Page.boink`, `routes/about/Page.boink` and `routes/[...path]/Page.boink` (the not-found page) beside `app.roc`, and a `.gitignore` (`.boink/` and, on the web, `dist/`); no `Build.roc` (on the web the defaults are a site in `dist/` at `/`; Blitz has no `www/` or site). Its template is `templates/new/web-routes/` or `templates/new/blitz-routes/`, which are not `--platform` names. A Blitz app starts at `--route=/url` (the arguments of the app). |
| `--urls=FILE` | Take the bundle URLs from FILE, a `urls.txt` or a `manifest-macos.json`, and do not download them. |

The directory must be empty or must not exist. boink writes `app.roc`, `Counter.boink` (a counter) and `.gitignore` (the one line `.boink/`: the generated modules live in the hidden copy `.boink/<app>/`) from the template of the platform, and prints the next step (`boink dev app.roc` for web and Blitz, `boink build app.roc` for DVUI, macOS and Android). The header of `app.roc` names the bundles of the release of this boink: boink downloads `urls.txt` of its own version from the GitHub release (`manifest-macos.json` for `macos`) with `curl`, which follows redirects. The download has a time limit of 60 s. Without `curl`, use `--urls`. A dev build of boink has no release, so it needs `--urls`. The environment variable `BOINK_RELEASE_BASE` replaces the base URL `https://github.com/Karakatiza666/roc-boink/releases/download/`. It is a test hook: the release check uses it to point boink at a local server. boink uses only HTTPS, also after a redirect; plain HTTP is allowed only for a base on `http://127.0.0.1`. A downloaded list must be the one of this release: every URL must start with the download URL of this version.

### An Android app

`boink new my-app --platform=android` makes an app on the bundle `roc-boink-android` (with core and `roc-boink-mobile`). The app is an archive for each ABI, and the bundle links the archives into an APK. You need the Android NDK 27.2.12479018 (`ANDROID_NDK_HOME`), the Android SDK (`ANDROID_HOME`), a JDK 21 and Gradle:

```sh
cd my-app
boink build --target=arm64glibc --output=app-arm64.a app.roc
boink build --target=x64glibc --output=app-x64.a app.roc
sh <roc cache>/<hash>/android/apk.sh apk out arm64-v8a=app-arm64.a x86_64=app-x64.a    # out/app-debug.apk
```

`<roc cache>/<hash>` is the directory of the unpacked `roc-boink-android` bundle in the Roc cache (the hash is in the platform URL of `app.roc`). `apk.sh` links each archive with the engine of the bundle and runs Gradle.

## Release bundles and using them

A user of a release takes two things: the URL of the platform bundle, which an app names in its header and Roc downloads, and the `boink` archive of their system. There is no SDK archive and no platform to copy into a project. The examples are in the repository (`examples/`, for Blitz `examples/blitz` and `examples/widgets`, for DVUI `examples/dvui`); guides: [docs/dvui/README.md](dvui/README.md), [docs/gpu/blitz-design.md](gpu/blitz-design.md).

`tools/zig/zig build release` builds the hosts and `boink`, then `scripts/release.sh` writes to `dist/<version>/`:

| File | Content |
|---|---|
| `roc-boink-core-<hash>.tar.zst` | The core package |
| `roc-boink-html-<hash>.tar.zst` | The HTML package |
| `roc-boink-html-widgets-<hash>.tar.zst` | The components package (`packages/ui` with `ui.css`, alias `ui`) |
| `roc-boink-valid-<hash>.tar.zst` | The validation package (`packages/valid`, alias `valid`; it depends on nothing, so a server can import it) |
| `roc-boink-markdown-<hash>.tar.zst` | The Markdown package (`packages/markdown`, alias `md`; `Md.parse` gives the blocks of a text as a plain tree; it depends on nothing) |
| `roc-boink-web-<hash>.tar.zst` | The web platform, one bundle for every app (hand-written or with templates) and every stage. Its root is the platform with the release host, so `roc build` makes the production build. `check/` is the platform with the check host and the render law check, and `dev/` the platform of `boink dev` with the files of its server (`www/dev.mjs`, `www/dev-client.js`, `www/runtime.js`, `www/router.js`); `boink check`, `boink build --check` and `boink dev` build on them |
| `roc-boink-runtime.js` | The browser runtime, without its comments: the file a page hosts, for a release build and a check build alike. The same file is `www/runtime.js` of `roc-boink-web`; `dev/www/` keeps the commented source |
| `roc-boink-router.js` | The router's add-on, without its comments (`www/router.js` of `roc-boink-web`; `dev/www/` keeps the commented source). A hand-written page that uses `core.Router` passes it to `mount` as `addons: { router: () => import('./roc-boink-router.js') }` |
| `urls.txt` | One line per bundle: name, then URL |
| `manifest.json` | Version, commit, Roc version, base URL, and for each bundle and the runtime: name, hash, file, URL, SHA-256, bytes |
| `header.roc` | An app header with the web platform and both packages, for a hand-written app and a template app alike |
| `SHA256SUMS` | The checksums of the other files (`sha256sum -c SHA256SUMS`) |
| `LICENSE`, `THIRD_PARTY_NOTICES.md`, `licenses-*` | The licenses. They are in every bundle too (there `licenses/`) |

The release `runtime.js` has its comments stripped: `roc-boink-runtime.js`, `www/runtime.js` of the release platform, the release flavor of the deploy examples (`scripts/ssr.sh build release`, `scripts/spa.sh build`), and the `web/runtime.js` sizes in `perf/sizes.tsv` (77,681 B in place of 119,573 B; 19,711 B in place of 33,935 B after Brotli). `scripts/strip-js-comments.mjs` does it with a JavaScript tokenizer, so strings, regular expressions and template literals stay as they are. It removes only comments, and lines that hold nothing but comments. It keeps `/*!`, `@license` and `@preserve` comments and `//# sourceMappingURL=` lines; `runtime.js` has none. It stops with an error where it cannot tell a regular expression from a division, and when its output does not give the same tokens as its input. Its tests compare its comments with those of Babel's parser (`zig build strip-js-test`, part of `test-node`). Development and check builds keep the commented source: `boink dev` (whose `dev.mjs` serves its own `www/runtime.js`, in `dev/www/` of `roc-boink-web`), `scripts/ssr.sh build check` and the dev server. `SPEC_WEB_RUNTIME=stripped` runs the web specs and their mutants on the stripped file (`scripts/spec-web.sh`).

A bundle file is `<name>-<hash>.tar.zst`. Roc checks the hash of the content, and takes the rest of the URL as the identity of the package, so the name is the same in every release and holds no version. `roc-boink-html` and the platforms hold the URL of `roc-boink-core`, so a release is for one base URL: `-Drelease-url` moves it, and a new version gives new bundles. The script ends with a check of the release from an empty Roc cache: it serves the bundles on a free port of `127.0.0.1` and runs `roc deps` and `roc check` on apps that name the release URLs, then `scripts/release-stages.sh`: a hand-written app and a template app on the `roc-boink-web` release URL, built release with plain `roc` (the size and sections of the build on the platform's path, and the size of its `perf/sizes.tsv` record), check with `boink build --check` and dev with the build line of `boink dev` (each the build with the replacement given by hand, not the release build, with the check or dev platform's export), one `boink build --check` that downloads the bundle itself, and `boink dev` on the URL app, whose server is `dev/www/dev.mjs` of the bundle. `dist/<version>/` is replaced only when all of this passed. Every header of a release names `roc-boink-core` by its one URL. Before an upload, run `RELEASE_GATE=1 tools/zig/zig build release-apps`: with `RELEASE_GATE=1` a Roc nightly that the basic-webserver release is not built for fails the run, and without it the SSR app is skipped with a warning. Upload its files to the release URL.

`scripts/release-platforms.sh <version>` adds the desktop platforms to `dist/<version>/` as URL platform bundles. It runs after `zig build release` and the host builds (`scripts/release-platforms.sh build`). `roc-boink-blitz-<hash>.tar.zst` is the Blitz platform: one `main.roc` for every app, and the dist host of x64glibc (x86_64 Linux, glibc 2.31 or newer), arm64glibc (AArch64 Linux) and x64mingw (x86_64 Windows). Each host is under `targets/<target>/` with its C runtime files, and its debug info is stripped. The license files are at the root. The bundle's `main.roc` names core by the release URL. Its `targets` lists only these three targets; the repository's `main.roc` also has the two macOS targets. The bundle has a row in `manifest.json` (`"kind": "platform"`: Roc lets a platform expand to 512 MiB, a package to 10 MiB) and in `urls.txt`. `header-blitz.roc` is its app header. A desktop app names it as a web app names `roc-boink-web`:

```roc
app [Model, main] {
	pf: platform "<roc-boink-blitz URL>",
	core: "<roc-boink-core URL>",
	html: "<roc-boink-html URL>",
}
```

The same run adds the plugin platform and its API package (`scripts/release-plugin.sh`) and the `boink` command for x86_64 Linux, AArch64 Linux, x86_64 Windows and Apple silicon macOS (`scripts/release-tools.sh`). Each `boink-<version>-<target>.tar.gz` has `bin/boink` (`bin/boink.exe` on Windows) and its license files, and has a row in `manifest.json` (`"kind": "tool"`) and in `SHA256SUMS`, but not in `urls.txt`, because Roc does not download it.

`scripts/release-platforms.sh check dist/<version>` checks the release on x86_64 Linux from an empty Roc cache, with the plugin platform and the boink archives. `fetch DIR` puts every bundle of a release directory into the caller's Roc cache, for a machine of another OS. `serve DIR` serves the directory on `127.0.0.1` and prints the local URL of each bundle.

The DVUI platform is one URL too, `roc-boink-dvui-platform-<hash>.tar.zst` (`scripts/release-dvui.sh <version>`, after `scripts/release-dvui.sh build`), with its vocabulary package `roc-boink-dvui`, and `header-dvui.roc` names both. The bundle's root is the window platform, so `roc build app.roc` makes the window app. `headless/` is the headless platform as a whole directory (no window, no SDL): `boink build --headless app.roc` builds a command-line tool on it (boink passes `--replace-dep <the platform URL> <roc cache>/<hash>/headless/main.roc` to roc; guide: [docs/dvui/README.md](dvui/README.md#release)). `scripts/release-dvui.sh check dist/<version>` builds and runs apps on both from an empty Roc cache.

To use a release in an app, take the header from `header.roc`. The app is one value, `main = App.{ init!, view }`:

```roc
app [Model, main] {
	pf: platform "<roc-boink-web URL>",
	core: "<roc-boink-core URL>",
	html: "<roc-boink-html URL>",
}

import html.Html exposing [el, text, text_of, on_click]
import core.App
import core.View
import core.Ctx

main = App.{ init!, view }
```

```sh
roc build --opt=size --specialize=yes --target=wasm32 --wasm-stack-size=1048576 --output=www/app.wasm app.roc
```

`--specialize=yes` picks lambda-set specialization, the `--opt=speed` default. Give it to `roc check`, `roc test` and every `--opt=size` or `--opt=dev` build: there the pinned nightly's default, the Boxy lowering, crashes on some views (roc-lang/roc#13687, #13688) and keeps unused host code in the wasm (roc-lang/roc#13690). boink passes it to roc itself (`boink check`, `boink build`, `boink dev`). A build of an app with `{#await}` parts takes about 90 s at `--opt=size` (`parts_tpl`, `plain_await_tpl`); others take 1 to 4 s.

That is the production build: the root of `roc-boink-web` is the release platform. While developing, the same app with the same header builds on the check and dev platforms that the bundle holds in `check/` and `dev/`: `boink check app.roc` type-checks against the check platform, `boink build --check ...` makes a check build (the render law and the debug check), and `boink dev app.roc` builds on the dev platform (a template app) or the check platform (any other app). boink gives roc `--replace-dep <the URL> <roc cache>/<hash>/check/main.roc` (or `dev/`), where the roc cache is `${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages` and the hash is the bundle file's name after its last `-`; when the bundle is not there yet, boink runs `roc deps` first. Plain `roc check app.roc` checks against the release platform, without the render law.

An app with templates uses the same header, gives the op list of its template as `ops` in its `main`, and builds with `boink build` (`tools/zig/zig build boink` makes `zig-out/bin/boink`), which takes the same options as `roc build`. A web app built with no `--output` gets a site instead of a wasm file: `dist/` (or the `Web.site` directory of its `Build.roc`) with the shell, `_boink/boot.js` and the hashed runtime and wasm, `www/` and a shell for each static route ([the site](GUIDE.md#the-site-of-a-web-build)); `--output=x.wasm` writes the wasm only, as roc does, and `boink site --wasm=x.wasm app.roc` writes the site of a wasm that exists. boink compiles the templates into a copy of the app in `.boink/` and writes nothing next to your sources: add `.boink/` to `.gitignore`.

```roc
app [Model, main] {
	pf: platform "<roc-boink-web URL>",
	core: "<roc-boink-core URL>",
	html: "<roc-boink-html URL>",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Page

main = App.{ init!, view, ops }

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
```

```sh
boink build --opt=size --specialize=yes --target=wasm32 --wasm-stack-size=1048576 --output=www/app.wasm app.roc
```

`www/index.html` imports `roc-boink-runtime.js` and calls `mount({ wasm: './app.wasm', root, flags: '', check })`, as `platforms/web/www/index.html` does. Set `check: true` only with a check build (`boink build --check`). Storage (`Ctx.load!` and the rest) keeps its keys under the mount option `storagePrefix`; the default is the path of the wasm URL and `:` (`/todos/app.wasm:` for `./app.wasm` on `/todos/`), so two apps on one origin keep apart and the app does not see the dev server's `boink-dev-keep`. Pass `storagePrefix` when the app's wasm URL changes between releases, or to share keys between apps.

## Run an app

```sh
tools/zig/zig build web-apps
node platforms/web/www/serve.mjs 8788 speed    # from the repo root
```

Then open <http://localhost:8788/counter/> or any other example by name.

## Add an app

1. Create `examples/<name>/app.roc` with optional modules next to it. Copy the header from `examples/counter/app.roc` (the same depth, so the same `../` paths).
2. Optional: `examples/<name>/www/index.html` (a plain shell with one `id="app"` and no script: boink adds its tags; else boink writes its own), `examples/<name>/www/test-page.html` (a page with its own mount script, hydration hooks or `?n=`, for `serve.mjs`, which prefers it; `boink dev` does not use it), and a browser test `tests/e2e/<name>_test.roc` or `examples/<name>/tests/*_test.roc`.

`zig build` finds new apps without a change to `build.zig`.
