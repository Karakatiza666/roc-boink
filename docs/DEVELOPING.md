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
- [Capped jobs](#capped-jobs)

## The layers

The [Shpadoinkle](https://shpadoinkle.org/concepts) UI model in [Roc](https://roc-lang.org) for the browser. A view is a pure function of one model, and an event handler is a continuation (`Model -> Model`). There is no `Msg` type and no `update` function to write.

It runs on the Boink block platform (`platforms/web/`), which updates only the DOM nodes that changed.

For native desktop apps there is the Blitz platform (`platforms/blitz`), which takes the same HTML views and CSS: [docs/RECIPES.md](RECIPES.md#5-desktop-on-blitz), recipe 5. The DVUI platform (native Linux apps, a GPU UI drawn with DVUI: [docs/dvui/README.md](dvui/README.md)) is a full target, on Linux, Windows and macOS (design: [DVUI_PARITY_DESIGN.md](DVUI_PARITY_DESIGN.md)). The design is in [docs/BOINK_SIGNALS.md](BOINK_SIGNALS.md), and the layers in [docs/BOINK_LAYERS_AND_TEMPLATES.md](BOINK_LAYERS_AND_TEMPLATES.md).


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
| `packages/rocco/` | The adapter from the rocconstein game packages to `Frame`, `GpuDevice`, `Render` and `Worker` (`packages/rocco/README.md`). No release bundle yet |
| `examples/` | Apps on the block platform. A file (`counter.roc`) or a directory with `app.roc`, optional `www/` and `tests/` (`todomvc/`, `shared/`) |
| `tests/unit/` | Expects that need both packages (TestHost checks of `Html` views, TodoMVC, shared state). Not released |
| `tests/e2e/` | Browser tests of the examples (`run.roc`, `Browser.roc`, `*_test.roc`) |
| `assets/readme/` | The pictures of the header of `README.md`. `scripts/gen-readme-header.py` generates them, and its first lines have the commands to run it |
| `hostlib/` | Host code of the block host, and the engine the hosts share (`hostlib/engine/`). See [hostlib/README.md](../hostlib/README.md) |
| `experiments/` | Design prototypes |
| `licenses/` | Licences of code taken from other projects: [Joy](../licenses/joy/README.md) |
| `scripts/` | `fetch-tools.sh` (toolchain), `roc-build-app.sh`, `e2e-web.sh`, `bench.sh`, `prerender.mjs` (used by the build), `release.sh` (release bundles), `release-platforms.sh` (the desktop platforms as URL platform bundles), `release-apps.sh` (apps on the bundles alone) |
| `build.zig` | Builds the hosts, the apps, and runs the tests |

## Setup

Requirements: Linux (x86_64 or arm64), `curl`, `python3` with PyYAML (`sudo apt install python3-yaml`), Node 22 or later for the tests that run JavaScript (the browser suites, `platforms/web/www/serve.mjs`, the `.mjs` reference of the comment stripper) and for the VS Code extension. `npm` for Playwright and the extension. No `boink` command needs Node, `boink dev` included. `xvfb`, `weston`, `bubblewrap`, `dbus-daemon` and `mesa-vulkan-drivers` (`sudo apt install xvfb weston bubblewrap dbus-daemon mesa-vulkan-drivers`) for the Blitz platform's window checks (`blitz-window`, `blitz-windows`, `blitz-dev-window`, `blitz-a11y`, `blitz-wayland`, `blitz-window-wayland`, `blitz-windows-wayland`, `blitz-dev-window-wayland`, and the window check of `blitz-release-smoke`): they run on a hidden display (`scripts/hidden-display.sh`: a bubblewrap sandbox with software Vulkan and Xvfb, or for `blitz-wayland` and the steps that end in `-wayland` weston, a Wayland compositor that runs without a screen, with no X server in the sandbox), so no window opens on yours; without one of these the steps are skipped (without `weston`, the four Wayland steps; without `xvfb`, the other four, and the window check of `blitz-release-smoke`, whose output and pass note then say `skipped (not passed)` and why). `blitz-a11y` and the Wayland steps also need `at-spi2-core` and `gir1.2-atspi-2.0`. Each window step names the windowing system of every window it opened, and fails when one is not on its own (X11 or Wayland). On Wayland two checks cannot run, and the pass note of `blitz-window-wayland` names them: Enter on a link (weston's headless backend has no keyboard) and a window closed while openers run (only the compositor closes a window); both run on X11.

The capped jobs (`scripts/job.sh`, the release platform steps and `scripts/perf-record.sh`, see [Capped jobs](#capped-jobs)) need `systemd-run` (package `systemd`) and a user systemd session: `systemd-run --user --scope true` must exit 0. A plain container has no such session. There, run a step by hand with `timeout N COMMAND` on a machine that no other user shares, and say in the log that no memory cap was set.

```sh
scripts/fetch-tools.sh    # Zig 0.17.0, Roc nightly 2026-12-28-23ebd0a (from .roc-version), Playwright 1.64.0 and Chromium into tools/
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

From a desktop session, start the browser suites and `scripts/ci.sh` with `env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS` before the command, so that no test reaches your display or your session bus. As a second guard, every launcher of headless Chromium in the repo also drops these three variables, and `XAUTHORITY` and `SSH_AUTH_SOCK`, from the browser's environment itself: the node scripts through `scripts/browser-env.mjs`, and the Roc tests that use roc-playwright (`tests/e2e/Browser.roc`, `examples/todomvc_l3/tests/TodoPage.roc`, `tests/spec/web.roc`, `tests/release/apps_test.roc`) from the Playwright driver's. The ci step `browser-env` (`tests/browser-env/run.sh`) checks each launcher against a fake browser.

Each build and test job runs capped; the tiers, the slots and the measured peak of each job are in [Capped jobs](#capped-jobs).

## Boink block platform

`platforms/web/` is the Roc platform for Boink apps on the web. The view is a value, `view : View(Model)`, built one time. Holes such as `text_of(|m| m.name)` read the model, and handlers such as `on_click(|m| ...)` are `Model -> Model`. After a handler, the Zig host calls only the holes of the scopes the write can reach and writes only the DOM nodes that changed, as in Solid and Svelte 5. There is no virtual DOM diff.

`examples/counter_l3/app.roc`, the smallest app:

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

Every platform takes this shape, `main : App(Model)` (core's `App`): the web, Blitz, DVUI and macOS platforms, and the test-only spec platform. `App` has `init!` and `view`, and the optional fields `ops` (a template app's op list, which boink generates), `keep` (the model kept over a rebuild in dev mode) and `dev` (written by `boink dev` only). A platform reads an optional field with `main.?ops`, and the compiler drops the code of a field the app does not give. DVUI draws from `ops` (an app with no `ops` has its `view` lowered at run time) and reads `keep` in a dev build; macOS draws from `ops` and reads `keep` and `dev` in a dev build. `scripts/migrate-app-main.py FILE...` rewrites an old header `app [Model, init!, view(, ops)(, keep)]` to this form. Per platform: [docs/BUILD_FLAVORS.md](BUILD_FLAVORS.md).

`examples/counter_l3/app.roc` names only `core` and `html`, so it builds under the release URLs as it is, once its three header paths are the URLs of `header.roc`. The examples and test pages that name a package no release holds build in a checkout only: `examples/ssr` (`site`, the local `examples/ssr/lib`), `examples/plugin`, `examples/docs_md` and `examples/export` (`plugin`, `md`), and the test pages that import `spec`.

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
| `computed`: a derived value that the engine caches and compares | engine built (K1, `5eec6e2`: the derive op, [examples/derived_l3/app.roc](../examples/derived_l3/app.roc)). The constructors `View.computed` and `Html.computed` are step K2, not built ([docs/BOINK_CONSOLIDATE.md:224](BOINK_CONSOLIDATE.md)) |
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

`perf/jfb/boink-keyed/` is a keyed entry for [js-framework-benchmark](https://github.com/krausest/js-framework-benchmark) (jfb): the template app `examples/jsbench`, as a release build at `--opt=speed`. Every run is local, with the harness at the pinned commit `0f4e789`. A smaller number is better.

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
boink new my-app                     # a web app; then: cd my-app && boink dev
boink new my-app --platform blitz    # then: cd my-app && boink dev
boink new my-app --routes            # a routed web app: routes/ with a layout, a page, about and a not-found page
boink new my-app --routes --platform blitz   # the same routes on Blitz; then: cd my-app && boink dev
boink new my-app --routes --platform dvui    # the same routes in a DVUI window; then: cd my-app && boink dev
boink new my-app --platform=android  # an Android app; then: cd my-app && boink dev --host=android
boink new my-app --platform=ios      # an iOS app; then: cd my-app && boink dev --host=ios
```

`boink dev` (build, watch, a markup change with no build, the model kept over a build) runs on the web, Blitz, macOS and DVUI platforms, from the release bundles with only `roc` and `boink`. A phone app runs it with `--host=android` (an emulator or a phone) or `--host=ios` (the iOS simulator on a Mac) ([GUIDE](GUIDE.md#run-a-phone-app-in-dev-mode)). On macOS the window keeps its place over a build.

| Flag | Meaning |
|---|---|
| `--platform=NAME` | The platform of the app: `web` (the default), `blitz`, `dvui`, `macos`, `android` or `ios`. The names are the directories of `templates/new/`. |
| `--routes` | A routed app on the web (the default), Blitz (`--platform=blitz`) or DVUI (`--platform=dvui`); the other platforms give an error that names these. `routes/Layout.boink`, `routes/Page.boink`, `routes/about/Page.boink` and `routes/[...path]/Page.boink` (the not-found page) beside `app.roc` in `src/`, `lib/` directories with a `.gitkeep`, on the web an empty `src/www/`, and a `.gitignore` (`.boink/` and, on the web, `dist/`); no `Build.roc` (on the web the defaults are a site in `src/dist/` at `/`; Blitz and DVUI have no `www/` or site). Its template is `templates/new/web-routes/`, `templates/new/blitz-routes/` or `templates/new/dvui-routes/`, which are not `--platform` names. The DVUI pages move with buttons that call `Router.push!`, since DVUI has no `<a href>` links. A Blitz app starts at `--route=/url`, and a DVUI app at its first argument (the arguments of the app). |
| `--urls=FILE` | Take the bundle URLs from FILE, a `urls.txt` or a `manifest-macos.json`, and do not download them. boink writes each URL as it is, so a relative path starts at `src/`, the directory of `app.roc`. |

The directory must be empty or must not exist. From the template of the platform, boink writes `src/app.roc`, `src/lib/components/Counter.boink` (a counter) and the directories `src/routes/`, `src/lib/functions/`, `src/lib/types/` and `src/lib/services/`, each with a `.gitkeep`. An empty `routes/` is no route tree. It also writes `.gitignore`. The generated modules are in the hidden copy `src/.boink/<app>/`. boink prints the next step (`boink dev` for web, Blitz, DVUI and macOS, `boink dev --host=android` for Android, `boink dev --host=ios` for iOS). The header of `app.roc` names the bundles of the release of this boink: boink downloads `urls.txt` of its own version from the GitHub release (`manifest-macos.json` for `macos`) with `curl`, which follows redirects. The download has a time limit of 60 s. Without `curl`, use `--urls`. A dev build of boink has no release, so it needs `--urls`. The environment variable `BOINK_RELEASE_BASE` replaces the base URL `https://github.com/Karakatiza666/roc-boink/releases/download/`. It is a test hook: the release check uses it to point boink at a local server. boink uses only HTTPS, also after a redirect; plain HTTP is allowed only for a base on `http://127.0.0.1`. A downloaded list must be the one of this release: every URL must start with the download URL of this version. The header ends with the entry `roc: "nightly-2026-12-28-23ebd0a"`, the Roc version of this release (the text of `.roc-version` when boink was built), so that another `roc` prints a `roc version mismatch` warning:

```roc
app [Model, main] {
	pf: platform "https://github.com/.../roc-boink-web-<hash>.tar.zst",
	core: "https://github.com/.../roc-boink-core-<hash>.tar.zst",
	html: "https://github.com/.../roc-boink-html-<hash>.tar.zst",
	roc: "nightly-2026-12-28-23ebd0a",
}
```

### An Android app

`boink new my-app --platform=android` makes an app on the bundle `roc-boink-android` (with core and `roc-boink-mobile`). The app is an archive for each ABI, and the bundle links the archives into an APK. You need the Android NDK 27.2.12479018 (`ANDROID_NDK_HOME`), the Android SDK (`ANDROID_HOME`), a JDK 21 and Gradle:

```sh
cd my-app
boink build --target=arm64glibc --output=app-arm64.a
boink build --target=x64glibc --output=app-x64.a
sh <roc cache>/<hash>/android/apk.sh apk out arm64-v8a=app-arm64.a x86_64=app-x64.a    # out/app-debug.apk
```

For the app's own id, name, version and release key, and for the AAB that Google Play takes, see [the guide](GUIDE.md#ship-a-phone-app-to-a-store).

`<roc cache>/<hash>` is the directory of the unpacked `roc-boink-android` bundle in the Roc cache (the hash is in the platform URL of `src/app.roc`). `apk.sh` links each archive with the engine of the bundle and runs Gradle.

## Release bundles and using them

A user of a release takes two things: the URL of the platform bundle, which an app names in its header and Roc downloads, and the `boink` archive of their system. There is no SDK archive and no platform to copy into a project. The examples are in the repository (`examples/`, for Blitz `examples/blitz` and `examples/widgets_l3`, for DVUI `examples/dvui`); guides: [docs/dvui/README.md](dvui/README.md), [docs/gpu/blitz-design.md](gpu/blitz-design.md).

`tools/zig/zig build release` builds the hosts and `boink`, then `scripts/release.sh` writes to `dist/<version>/`:

| File | Content |
|---|---|
| `roc-boink-core-<hash>.tar.zst` | The core package |
| `roc-boink-html-<hash>.tar.zst` | The HTML package |
| `roc-boink-html-widgets-<hash>.tar.zst` | The components package (`packages/ui` with `ui.css`, alias `ui`) |
| `roc-boink-valid-<hash>.tar.zst` | The validation package (`packages/valid`, alias `valid`; it depends on nothing, so a server can import it) |
| `roc-boink-markdown-<hash>.tar.zst` | The Markdown package (`packages/markdown`, alias `md`; `Md.parse` gives the blocks of a text as a plain tree; it depends on nothing) |
| `roc-boink-rocl-<hash>.tar.zst`, `rocl-<hash>.tar.zst` | The reader of `.rocl` files (`packages/rocl`, alias `rocl`) and the program `rocl` (`programs/rocl`), which `roc install rocl URL` builds. `urls.txt` has the package only, because no header names an app |
| `rocco-<hash>.tar.zst`, `roc-boink-live-<hash>.tar.zst`, `roc-boink-devmode-<hash>.tar.zst` | For games: the adapter of rocconstein (`packages/rocco`), a game that goes on after a change in `boink dev` (`packages/live`), and what a package does only in `boink dev` (`packages/devmode`) |
| `roc-boink-web-<hash>.tar.zst` | The web platform, one bundle for every app (hand-written or with templates) and every stage. Its root is the platform with the release host, so `roc build` makes the production build. `check/` is the platform with the check host and the render law check, and `dev/` the platform of `boink dev` with the files of its client (`www/dev-client.js`, `www/runtime.js` and the add-ons; the server is part of boink); `boink check`, `boink build --check` and `boink dev` build on them |
| `roc-boink-runtime.js` | The browser runtime, without its comments and indentation: the file a page hosts, for a release build and a check build alike. The same file is `www/runtime.js` of `roc-boink-web`; `dev/www/` keeps the commented source |
| `roc-boink-router.js` | The router's add-on, without its comments and indentation (`www/router.js` of `roc-boink-web`; `dev/www/` keeps the commented source). A hand-written page that uses `core.Router` passes it to `mount` as `addons: { router: () => import('./roc-boink-router.js') }` |
| `urls.txt` | One line per bundle: name, then URL |
| `manifest.json` | Version, commit, Roc version, base URL, and for each bundle and the runtime: name, hash, file, URL, SHA-256, bytes |
| `header.roc` | An app header with the web platform and both packages, for a hand-written app and a template app alike |
| `SHA256SUMS` | The checksums of the other files (`sha256sum -c SHA256SUMS`) |
| `LICENSE`, `THIRD_PARTY_NOTICES.md`, `licenses-*` | The licenses. They are in every bundle too (there `licenses/`) |

The release `runtime.js` and its add-ons have their comments and indentation stripped: `roc-boink-runtime.js`, `www/runtime.js` of the release platform, the release flavor of the deploy examples (`scripts/ssr.sh build release`, `scripts/spa.sh build`), and the `web/runtime.js` sizes in `perf/sizes.tsv` (77,681 B in place of 119,573 B; 19,711 B in place of 33,935 B after Brotli). `boink strip-js IN OUT` does it (`zig/boink/src/jsstrip.zig`, a JavaScript tokenizer, so strings, regular expressions and template literals stay as they are. It removes comments, the lines that hold nothing but comments, and the spaces and tabs at the start of a line. A line break stays, so an error names the same line as with the indentation. The lines of a template literal, of a continued string and of a kept comment keep theirs. It keeps `/*!`, `@license` and `@preserve` comments and `//# sourceMappingURL=` lines; `runtime.js` has none. It stops with an error where it cannot tell a regular expression from a division, and when its output does not give the same tokens as its input. Its tests (`zig build strip-js-test`, part of `test-node`) compare its output with `scripts/strip-js-comments.mjs`, the reference that stays, and its comments with those of Babel's parser. Development and check builds keep the commented source: `boink dev` (which serves the `www/runtime.js` of `dev/www/` in `roc-boink-web`), `scripts/ssr.sh build check` and the dev server. `SPEC_WEB_RUNTIME=stripped` runs the web specs and their mutants on the stripped file (`scripts/spec-web.sh`).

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
roc build --opt=size --specialize=yes --target=wasm32 --wasm-stack-size=1048576 --output=src/www/app.wasm src/app.roc
```

`--specialize=yes` picks lambda-set specialization, the `--opt=speed` default. Give it to `roc check`, `roc test` and every `--opt=size` or `--opt=dev` build: there the pinned nightly's default, the Boxy lowering, crashes on some views (roc-lang/roc#13687, #13688) and keeps unused host code in the wasm (roc-lang/roc#13690). boink passes it to roc itself (`boink check`, `boink build`, `boink dev`). A build of an app with `{#await}` parts takes about 90 s at `--opt=size` (`parts`, `plain_await`); others take 1 to 4 s.

That is the production build: the root of `roc-boink-web` is the release platform. While developing, the same app with the same header builds on the check and dev platforms that the bundle holds in `check/` and `dev/`: `boink check` type-checks against the check platform, `boink build --check ...` makes a check build (the render law and the debug check), and `boink dev` builds on the dev platform (a template app) or the check platform (any other app). boink gives roc `--replace-dep <the URL> <roc cache>/<hash>/check/main.roc` (or `dev/`), where the roc cache is `${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages` (on Windows `%LOCALAPPDATA%\roc\packages` when `XDG_CACHE_HOME` is not set) and the hash is the bundle file's name after its last `-`; when the bundle is not there yet, boink runs `roc deps` first. Plain `roc check src/app.roc` checks against the release platform, without the render law.

An app with templates uses the same header, gives the op list of its template as `ops` in its `main`, and builds with `boink build` (`tools/zig/zig build boink` makes `zig-out/bin/boink`), which takes the same options as `roc build`. A web app built with no `--output` gets a site instead of a wasm file: `src/dist/` (or the `Web.site` directory of its `Build.roc`) with the shell, `_boink/boot.js` and the hashed runtime and wasm, `www/` and a shell for each static route ([the site](GUIDE.md#the-site-of-a-web-build)); `--output=x.wasm` writes the wasm only, as roc does, and `boink site --wasm=x.wasm` writes the site of a wasm that exists. boink compiles the templates into a copy of the app in `.boink/` and writes nothing next to your sources: add `.boink/` to `.gitignore`.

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
boink build --opt=size --specialize=yes --target=wasm32 --wasm-stack-size=1048576 --output=src/www/app.wasm
```

`src/www/index.html` imports `roc-boink-runtime.js` and calls `mount({ wasm: './app.wasm', root, flags: '', check })`, as `platforms/web/www/index.html` does. Set `check: true` only with a check build (`boink build --check`). Storage (`Ctx.load!` and the rest) keeps its keys under the mount option `storagePrefix`; the default is the path of the wasm URL and `:` (`/todos/app.wasm:` for `./app.wasm` on `/todos/`), so two apps on one origin keep apart and the app does not see the dev server's `boink-dev-keep`. Pass `storagePrefix` when the app's wasm URL changes between releases, or to share keys between apps.

## Run an app

```sh
tools/zig/zig build web-apps
node platforms/web/www/serve.mjs 8788 speed    # from the repo root
```

Then open <http://localhost:8788/counter/> or any other example by name.

## Add an app

1. Create `examples/<name>/app.roc` with optional modules next to it. Copy the header from `examples/counter_l3/app.roc` (the same depth, so the same `../` paths).
2. Optional: `examples/<name>/www/index.html` (a plain shell with one `id="app"` and no script: boink adds its tags; else boink writes its own), `examples/<name>/www/test-page.html` (a page with its own mount script, hydration hooks or `?n=`, for `serve.mjs`, which prefers it; `boink dev` does not use it), and a browser test `tests/e2e/<name>_test.roc` or `examples/<name>/tests/*_test.roc`.

`zig build` finds new apps without a change to `build.zig`.

## Capped jobs

On a machine that many sessions share, run each build or test through `scripts/job.sh heavy|medium [--timeout N] [--peak] -- <command>`. It needs `systemd-run` and a user systemd session ([Setup](#setup)). It holds a slot of its tier for the job's lifetime and runs the command in a `systemd-run --user --scope` with a memory cap, no swap and a time limit. The locks are in the main checkout's `.tmp/`, so the slots are shared by all worktrees. Exit 137 is a kill (the wrapper says whether the memory cap did it), and 124 is the timeout. `--peak` prints the scope's `memory.peak`. The log of a job has `[job] slot <lock> taken at <time>` when it gets its slot and `[job] ran N s` at the end, the run time on `CLOCK_MONOTONIC` without the slot wait. With `JOB_TIER=medium` (or `heavy`), `scripts/ci.sh` and `scripts/perf-record.sh` run each step through `job.sh` in that tier.

| Tier | Slots (locks in `.tmp/`) | MemoryMax | Swap | Timeout |
|---|---|---|---|---|
| heavy | 4: `heavy.lock` (the lock that `flock .tmp/heavy.lock` users take), `heavy2.lock`, `heavy3.lock`, `heavy4.lock` | 16G | 0 | 600 s at most |
| medium | 2: `medium1.lock`, `medium2.lock` | 6G | 0 | 600 s at most |

A job runs as medium when its measured peak is about 4 GB or less, so it has headroom under 6G. A build of the Roc compiler is always heavy. A job that needs more than 16G, such as a zig build of the Roc compiler itself, takes several slots with `scripts/job.sh --slots heavy=N[,medium=M] [--mem SIZE] -- <command>` (N from 0 to 4, M from 0 to 2): its MemoryMax is the sum of its slots (16G each heavy, 6G each medium) or a smaller `--mem`. It keeps the slots it gets while it waits for the rest, and only one such job gathers at a time (`.tmp/multi.lock`), so it is not starved and cannot deadlock. Do not hold one lock while waiting for another in a script of your own; use `--slots`. One step that cannot be split, such as a ReleaseFast compile of the Roc compiler, may take up to 1800 s with `--long`, and only with `--slots heavy=3` or `--slots heavy=4`; every other job has 600 s at most. Peaks measured with `--peak` (worktree with a cold Zig cache, `-Droc=tools/roc/roc`):

| Job | Peak | Tier |
|---|---|---|
| `zig build boink` (cold) | 2.1 GiB | medium |
| `zig build --build-file zig/boink/build.zig -Dtarget=x86_64-linux -Dcpu=baseline -Dstrip` (cold; the boink of package-blitz.sh, 119 s; for aarch64-macos.15.0, 1.0 GiB, 35 s) | 1.2 GiB | medium |
| ci step `boink-build` (tests/ci/boink_build_test.sh and gate_fixes_test.sh, read files only, about a second) | 11 MiB | medium |
| `roc check packages/core/main.roc` | 125 MiB | medium |
| `roc test packages/core/main.roc` (and `packages/html`) | 16 MiB | medium |
| `zig build boink-test` | 668 MiB | medium |
| `zig build plugin-host` (the plugin platform's host, cold 19 s) | 444 MiB | medium |
| ci step `plugin-e2e` (`zig build plugin-e2e`: the boink build, then tests/plugin/run.sh, about 20 s with boink built) | 1.6 GiB | medium |
| ci step `tutorial` (`scripts/tutorial-check.sh web`: `boink check`, `boink test` and `boink build` of the lessons of tutorial/basics, web, routes, assets, data, templates and motion, and the README blocks and links; measured with the 21 basics and web lessons alone: 98 s cold, with the boink and web host builds of a new worktree; 30 s warm) | 4.7 GiB cold (4993544192 B); 230 MiB warm | heavy |
| ci step `tutorial-desktop` (`scripts/tutorial-check.sh blitz`: the Blitz lessons checked and built, and the scripts of tests/tutorial/blitz run headless; 148 s cold with 6 lessons, with the Blitz host's cargo build, `scripts/blitz.sh host`; 8 s warm) | 5.3 GiB cold (5674024960 B); 555 MiB warm | heavy |
| ci steps `tutorial-dvui` and `tutorial-macos` (`scripts/tutorial-check.sh dvui`, `macos`: the lessons checked, tested when they have an `expect`, linked with the headless DVUI host or the Linux test host of macOS, and the scripts of tests/tutorial/dvui and tests/tutorial/macos run) | not measured | medium |
| ci step `tutorial-phone` (`scripts/tutorial-check.sh phone`: the Android lessons checked, and tested when they have an `expect`, never built, and their README blocks and links) | not measured | medium |
| `boink check` of an app with a `Build.roc` (examples/plugin): the plugin runner build, cold 2.8 s (an empty roc cache), 3.1 s (a new key, roc cache warm); a stored runner 0.18 s, 80 MiB | 155 MiB | medium |
| `zig build boink-lsp-test` (all of `tests/lsp/run.sh`) | 236 MiB | medium |
| `zig build boink-lsp-test-1` to `-3` (ci steps `boink-lsp-1` to `-3`, `--only boink-lsp` names the three: the broken-buffer sweep on every third template each, part 1 also the other checks of `tests/lsp/`; 35, 29 and 31 s at a load average of 7 to 9, where the one step took 472 to 547 s) | 160 MiB (part 1), 44 MiB (part 3) | medium |
| `zig build spec-native` | 457 MiB | medium |
| `zig build spec-web-build` (ci step `spec-web-build`: the 63 apps of the web specs and their mutants' specs, hydrate and the web runner; 83 s warm, 139 s in a new worktree, which also builds the web hosts and boink, at a load average of 4 to 6) | 1627 MiB with an empty zig cache in a new worktree, about 1.6 GiB warm (2026-12-10) | medium |
| `zig build spec-web-apps -Dprebuilt-apps -Dprebuilt-spec-web` (ci step `spec-web-apps`: the 48 specs only, on the apps of `apps` and the runner of `spec-web-build`; 51 s at a load average of 5 to 9, 122 s at 10 to 13; 250 s when it built the apps itself) | 373 to 380 MiB | medium |
| `zig build spec-web -Dprebuilt-spec-web` (ci step `spec-web`: the specs only, 87 s; 798 MiB when it built its apps itself) | 388 to 397 MiB | medium |
| `zig build spec-web-mutants-1` to `spec-web-mutants-7` (seven parts; 199 to 243 s each; with `-Dprebuilt-spec-web` `spec-web-mutants-1` ran 158 s warm with 17 of the 117 mutants; three mutant runners are built at once). Each mutant run is a scope of its own with `MemoryMax=1.5G` (`scripts/mutant-cap.sh`), outside the step's scope: 197 to 299 MiB, and a mutant that loops ends at its 1.5G cap (2026-12-10) | 2.6 to 2.7 GiB (parts 1 to 4, measured 2026-12-10) | medium |
| `zig build e2e-web-1` to `e2e-web-7 -Dprebuilt-apps` (98 to 157 s each; `e2e-web-6` and `e2e-web-7` 122 and 119 s alone) | 1.1 to 1.7 GiB (`e2e-web-1` 1.7 GiB) | medium |
| `zig build e2e-templates-2` to `-4` (ci steps of the same names, the template browser tests of `scripts/boink-e2e.sh` but TodoMVC's; 158, 188 and 140 s at a load average of 10 to 12) | 733, 452 and 465 MiB; 2.3 GiB with a cold build of the check host and boink | medium |
| `zig build web-apps` (all apps, one job; 200 to 283 s warm, 260 to 318 s in a new worktree, which also builds the web hosts and boink, at a load average of 6 to 16) | 569 to 649 MiB warm; 2.0 to 2.3 GiB in a new worktree | medium |
| `zig build web-apps-1` to `-3` (ci steps `apps-1` to `apps-3`, `--only apps` names the three; a third of the apps each; in a new worktree at a load average of 6 to 9: 243, 191 and 111 s, part 1 with the cold build of the web hosts and boink; 157, 192 and 105 s in a second run) | 2.3 GiB (part 1, cold); 390 to 706 MiB | medium |
| `zig build test-roc` (135 s cold at a load average of 5 to 7; 1 s with roc's cache). Its largest part is `roc test --no-cache --specialize=yes tests/unit/main.roc`: 6.5 GiB; 4.3 GiB without TestHostTests, which `test-roc-host` runs. A warm run that roc's cache answers takes about 1 s and 40 MiB, so a measure after a run is not the peak; cold here is an empty roc cache (`XDG_CACHE_HOME` a new directory). `scripts/ci.sh` runs it in a heavy slot also with `JOB_TIER=medium` (`HEAVY_STEPS`) | 3.2 GiB cold (3392036864 B); 40 MiB warm | heavy |
| `zig build test-roc-host` (ci step `test-roc-host`: `roc test --specialize=yes tests/unit/TestHostTests.roc` alone; TestHost compiles again for each model type of its tests, so with the rest of tests/unit a cold run went past 16G; 152 s cold at a load average of 5 to 7) | 13.5 GiB cold (14459875328 B) | heavy |
| `zig build test-native` (64 to 78 s) | 1.1 GiB | medium |
| `zig build test-node -Dprebuilt-apps` (22 s; 228 to 335 s when it builds the apps) | 1.2 GiB | medium |
| `zig build e2e-native` (8 s) | 1.3 GiB | medium |
| `zig build release` (24 to 33 s with its check `scripts/release-stages.sh`; `scripts/release.sh` measured alone) | 770 MiB | medium |
| `zig build release-apps` (68 s) | 689 MiB | medium |
| ci step `release-dvui` (the DVUI bundles: the two host builds, `zig build release` into a scratch dist, `scripts/release-dvui.sh 0.0.2` and `check`, and the mutants of `tests/release/dvui_mutants/run.sh`, each in a job of its own; 304 s in all with the hosts built, `CI_PEAK=1`) | 1.6 GiB (`zig build release`; `release-dvui.sh` 376 MiB, its `check` 441 MiB, a mutant 0.39 to 1.7 GiB) | medium |
| ci step `release-tools` (`scripts/release-tools.sh build-one` for x86_64-linux, aarch64-linux, x86_64-windows and aarch64-macos, one job each, cold 64 to 152 s; then `tests/release/tools_test.sh`, 290 MiB) | 920 MiB to 1.4 GiB | medium |
| ci step `release-boink-tool` (`zig build boink-tool-host`, cold 69 s; then `tests/release/boink_tool_test.sh`, 250 MiB) | 5006 MiB with a cold host (2026-12-10) | heavy |
| ci step `browser-env` (`tests/browser-env/run.sh`; 138 to 243 s, four Roc builds) | 996 MiB to 1.0 GiB | medium |
| ci step `jfb` (`scripts/jfb.sh ci`: the tables of the two READMEs compared with the newest run file, the harness fetched, the entry built, `isKeyed` and the smoke run; 45 s with the web hosts and boink built; `scripts/jfb.sh build` alone in a new worktree, which also builds them, 81 s) | 1.1 GiB; 2.4 GiB for the build in a new worktree | medium |
| `scripts/jfb.sh table --readme --from FILE` (the tables of a run file; under 1 s) | 16 MiB | medium |
| `zig build dvui-check` | 395 MiB | medium |
| `zig build spec-dvui` | 1.3 GiB | medium |
| `zig build spec-dvui-1`, `spec-dvui-3` (the specs of every third app; 145 and 128 s on nightly-2026-11-30-67e986d) | 486 and 494 MiB | medium |
| `zig build spec-dvui-mutants` (5 mutants; 140 s) | 352 MiB | medium |
| `zig build dvui-tpl` | 1.3 GiB | medium |
| `zig build macos-engine-test` | 265 MiB | medium |
| ci step `macos-linux-spec` (`zig build macos-linux-spec`: the macOS specs on the Linux test host and their mutants; 145 to 163 s warm; 514 MiB warm, about 5 GiB with a cold boink and test host, so `HEAVY_STEPS`) | 5 GiB cold | heavy |
| ci step `grammar` (`editors/tree-sitter-boink/test/run.sh`; under a second) | 26 MiB | medium |
| ci step `vscode` (editors/vscode: `npm ci`, check, test, the grammar tests, the VSIX, `tests/release/vscode_test.sh`; six jobs, 4 to 6 s with the npm cache warm) | 50 to 533 MiB (`npm ci` the most) | medium |
| `zig build spec-blitz` (Blitz host already built; 264 to 466 s, so ci runs it in three parts) | 3.2 GiB (3.9 GiB when it rebuilt the spec flavor of the host crate) | medium |
| `zig build spec-blitz-1` to `spec-blitz-3` (Blitz host already built; the specs of every third app; 103 to 136 s each warm at a load average of 6 to 8, 185 s in a new worktree with the spec flavor built) | 1.4 to 2.0 GiB warm; up to 3.9 GiB in a new worktree | medium |
| `zig build spec-blitz-mutants-1`, `spec-blitz-mutants-2` (Blitz host already built; 93 and 103 s warm, 20 and 19 of the 39 mutants) | 1.4 to 1.6 GiB | medium |
| ci step `blitz-window` (Blitz host already built, as for the next four; 87 to 114 s) | 1.1 GiB | medium |
| ci step `blitz-windows` (9 to 16 s) | 1.3 GiB | medium |
| ci step `blitz-dev-window` (76 to 115 s; the peak with a rebuild of a host flavor, 1.2 to 1.7 GiB warm) | 2.0 GiB | medium |
| ci step `blitz-a11y` (52 to 71 s) | 1.2 GiB | medium |
| ci step `blitz-wayland` (33 to 38 s) | 570 to 583 MiB | medium |
| ci step `blitz-window-wayland` (108 to 109 s) | 666 to 815 MiB | medium |
| ci step `blitz-windows-wayland` (8 s) | 495 to 903 MiB | medium |
| ci step `blitz-dev-window-wayland` (74 s) | 1.3 GiB | medium |
| `zig build dvui-test-engine` (`scripts/ci.sh` runs it in a heavy slot also with `JOB_TIER=medium`: `HEAVY_STEPS`) | 4.5 GiB | heavy |
| `scripts/blitz.sh host` (cargo build of the Blitz host; ci step `blitz-host`, always in a heavy slot; 165 s in a new worktree) | 5.0 to 5.3 GiB | heavy |
| `scripts/blitz.sh host-deps` (every dependency of the Blitz host, `scripts/cargo-deps.sh`; the first job of ci's `blitz-host`, then `scripts/blitz.sh host` builds the host crate and the engine: cold 216 s and 20 s at a load average of 25, against 186 s in one job; warm 0 and 1 s) | 5.1 GiB cold; 734 MiB for the `host` after it | heavy |
| `scripts/package-blitz.sh build host-deps`, then `host` (dist profile; cold 102 to 128 s, then 142 s for the fat LTO of the host crate, against 263 s for one host in one job; warm 0, 0, 1 s) | 5.6 GiB for host-deps, 2.6 GiB for a host crate | heavy |
| `scripts/blitz.sh cross-deps TRIPLE`, then `cross TRIPLE` (ci's `blitz-cross-*`, two jobs; cold aarch64-unknown-linux-gnu 235 s and 31 s, x86_64-pc-windows-gnullvm 136 s and 60 s; warm 1 and 7 s) | 4.1 to 5.0 GiB for cross-deps (heavy slot in ci); 1.2 to 1.4 GiB for cross | heavy |

`zig build test` is the four parts `test-roc`, `test-native`, `test-node` and `e2e-native` (the TestHost programs of `tests/native`), the browser suite is the parts `e2e-web-1` to `e2e-web-7`, and the Blitz specs `zig build spec-blitz` are the parts `spec-blitz-1` to `spec-blitz-3` (the specs of every third app each): `scripts/ci.sh` runs each as its own step, after the steps `apps-1` to `apps-3` (`zig build web-apps-1` to `-3`, a third of the apps each; `apps` names the three in `--only` and `--skip`), with `-Dprebuilt-apps` when all three passed, so a part does not build the apps again. A run of e2e-web parts without `apps` (`--only e2e-web-2`) runs the three too, as jobs of their own before them: a part that built the apps in its own job reached the 600 s cap under load. Only `--skip apps` (or of one of its parts) leaves the build to each part. `scripts/ci.sh` times each step on `CLOCK_MONOTONIC`, so a suspend does not count; the time includes the wait for a slot. With `JOB_TIER`, the line of a step also shows its jobs' own time, `(ran N s)`, the slot wait excluded: the sum of the `[job] ran` lines of its log. `results.tsv` keeps the time with the wait. A step that builds the Blitz host when it is stale (`spec-blitz` and its parts, `spec-blitz-mutants-*`, the `blitz-test-*` parts, the Blitz window steps) is heavy unless `scripts/blitz.sh host` ran first. So `scripts/ci.sh` runs the step `blitz-host` before them also when they are wanted without it (`--only spec-blitz-2`), as a job of its own in a heavy slot, also with `JOB_TIER=medium`: a part that built the host in its own job reached the 600 s cap. When `blitz-host` fails, those steps fail without a run. Only `--skip blitz-host` leaves the build to each step. In the same way, `spec-web` and the parts `spec-web-mutants-1` to `-7` run on what the step `spec-web-build` built (`scripts/spec-web.sh --build`: the apps of their specs, hydrate and the web runner, into `.tmp/spec-web-build`), with `-Dprebuilt-spec-web`, and `scripts/ci.sh` runs `spec-web-build` before them also when they are wanted without it (`--only spec-web`), as a job of its own: `spec-web`, which built its apps in its own job, reached the 600 s cap under load before a spec ran. When `spec-web-build` fails, those steps fail without a run; a run whose build is missing or stale fails at once and builds nothing. Only `--skip spec-web-build` leaves the build to each step, and `zig build spec-web` alone still builds first. `spec-web-apps` runs on both builds, the apps of `apps` and the runner of `spec-web-build`, so a run of it runs both steps first, and it fails without a run when either failed; a run whose apps are stale (their stamp, `build/OPT/web-apps.stamp`, is not the tree's) fails at once. That stamp is written by `zig build web-apps` or, after the parts, by `zig build web-apps-stamp` (the last part's job in `scripts/ci.sh`), and only when the stamp of each part (`web-apps-N.stamp`) is the tree's. A job that is not in the table runs as heavy with `--peak` until its peak is known.

On GitHub: push to a `linux-ci-*` branch, and the workflow `linux-steps` (`.github/workflows/linux-steps.yml`) runs the steps that no other workflow runs and that take less than about 5 minutes. `scripts/ci-steps-check.py` (step `package-toml`) fails for a step of `scripts/ci.sh` or of `build.zig` that nothing runs on GitHub, unless its lists `LOCAL` and `BUILD` name it with a reason.
