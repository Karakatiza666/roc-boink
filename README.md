<p align="center">
  <img src="assets/logo/logo-min.svg" alt="Boink logo: two black holes spiralling together" width="120" height="120">
</p>

# Boink

> /boink/ (the correct phonetic transcription for it): the sound two colliding black holes make.

Boink is a UI framework for [Roc](https://roc-lang.org): [the Shpadoinkle architecture](https://shpadoinkle.org/concepts) in Roc. Your app has one model. A view is a pure function of that model, and an event handler is a continuation, `Model -> Model`: there is no `Msg` type and no `update` function to write. You write views in `.boink` files, single-file components that boink compiles ahead of time into precise DOM updates, so a click touches only the nodes that depend on what it changed. The same views run on the web (WebAssembly), as native desktop apps with Blitz or DVUI, and on macOS.

## Why Boink

- **Precise updates, decided at build time.** boink works out which part of the model each handler writes and which parts of the view read it, so an event calls only the holes it can change. No virtual DOM, no signal objects ([how it works](docs/DEVELOPING.md#precompiled-hole-tracking)).
- **`.boink` templates.** HTML with Roc in the holes, plus `{#if}`, `{#each}`, `{#await}` and `{#match}` blocks, and `bind:` ([the guide](docs/GUIDE.md), [design](docs/TEMPLATES_DESIGN.md)).
- **Components.** Bindable props (`bind:count={total}`), value props and slots, `{@render children()}` ([components](docs/GUIDE.md#components-bindable-props), [slots](docs/GUIDE.md#component-children-slots)).
- **Effects through a context.** A handler that needs effects takes `ctx` as its second parameter, `onclick={|_, ctx| ...}`; a handler with one parameter is pure.
- **Tasks and `{#await}`.** Direct-style code that waits in place, structured concurrency (`Task.all!`, `Task.scope!`), WebSockets, and a block that shows a pending, a result and an error part ([tasks](docs/GUIDE.md#tasks), [promises](docs/GUIDE.md#promises-await)).
- **Lazy lists.** `{#each rows as r (r.id) lazy}` mounts only the rows in view, with rows of any height, scrolling from code (`ctx.scroll_to!`) and a handler for the rows in view; every web host carries it, and [perf/feature-costs.tsv](perf/feature-costs.tsv) has its cost ([lazy lists](docs/GUIDE.md#lazy-lists)).
- **Server-side rendering and hydration.** Render a page per request on a server, then hydrate it in the browser ([recipe 3](docs/RECIPES.md#3-ssr-with-hydration)).
- **Desktop and macOS.** Blitz (HTML and CSS in a native window), DVUI, and AppKit on macOS, from the same model and handlers ([platforms](#platforms)).
- **`boink dev`.** Build, watch, a markup edit with no build, and the model kept over a rebuild, on every platform.
- **Editor support.** A language server (`boink lsp`) with diagnostics, completion, hover and go to definition, and extensions for VS Code and Zed ([editors](docs/GUIDE.md#editors)).
- **Plugins.** Make a `.boink` module from another source format, such as the markdown plugin that turns `.md` files into pages ([plugins](docs/GUIDE.md#plugins)).
- **Tests without a browser.** `TestHost` runs a view on a model in pure Roc, and `boink test` runs your `expect`s ([recipe 8](docs/RECIPES.md#8-tests-testhost-and-specs)).

## A taste

A whole component, `Counter.boink`: assigning to `count` in a handler writes the model, and a handler that needs an effect names its context as a second parameter, `|_, ctx|`.

```
<script lang="roc">
Model : { count : I64 }
</script>
<script module lang="roc">
init! = |_args, _ctx| { count: 0 }
</script>

<div>
	<button onclick={|_| count = count - 1}>-</button>
	<b>{count}</b>
	<button onclick={|_, ctx| ctx.log!("count was ${count.to_str()}"); count = count + 1}>+</button>
	{#if count > 9}<p>That is a lot.</p>{/if}
</div>
```

A click rewrites the number in the `<b>`, and the `<p>` is mounted when `count` passes 9; nothing else is touched. Components and slots are in the [guide](docs/GUIDE.md#components-bindable-props).

## Install

On Linux (x64, arm64), macOS on Apple silicon and Windows (x64), install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.6
```

Always write `/boink` after the repository name. The bare repository name installs the tool as `roc-boink`. Talon takes the boink app bundle of the release, builds it with `roc build --opt` on the platform `roc-boink-tool`, and installs the executable as `boink`.

You also need a [Roc nightly](https://github.com/roc-lang/roc/releases) (the pinned one is in [`.roc-version`](.roc-version)) on your `PATH`, or pass `--roc=<path>` to boink.

Browsers: An app that sends HTTP, stores data with a task, or runs any task needs JSPI (JavaScript Promise Integration) in the browser. JSPI is on by default in Chrome and Edge 137, Firefox 153 and Safari 27 (macOS and iOS). In an older browser such an app does not start (`mount` rejects), and a server-rendered page stays readable. An app with no tasks needs no JSPI. Blitz, DVUI and macOS have no browser, so the floor does not apply to them.

When you run roc yourself (`roc check`, `roc test`, `roc run`, `roc build`), pass `--specialize=yes`. boink and the repo scripts pass it already. Without it the pinned compiler can crash on some apps ([docs/repro/view-persist-no-specialize.md](docs/repro/view-persist-no-specialize.md), [docs/DEVELOPING.md](docs/DEVELOPING.md#release-bundles-and-using-them)).

The tutorial and the examples follow the current main branch, so a released boink older than the next release may not accept every form; to build the latest boink from source, see [docs/DEVELOPING.md](docs/DEVELOPING.md#setup) (`scripts/fetch-tools.sh && tools/zig/zig build boink`, then `zig-out/bin/boink`).

## Quickstart

```sh
boink new my-app          # a web app: app.roc, Counter.boink and a .gitignore
cd my-app
boink dev app.roc         # build, serve and watch; prints http://127.0.0.1:8788/
```

`boink new` prints:

```
boink new: a web app in my-app. Next:
  cd my-app && boink dev app.roc
```

Open the address in your browser. Edit `Counter.boink`: a markup change appears with no build, and a code change rebuilds with the counter's value kept.

The project is two files. `app.roc` names the platform and the packages by their release URLs and wires up the template; `Counter.boink` is the counter. boink writes the modules it generates into a hidden copy, `.boink/<app>/`, and nothing next to your sources, so the `.gitignore` is the one line `.boink/`.

Then check, test and build:

```sh
boink check app.roc                                    # type-check, errors mapped to your .boink lines
boink test app.roc                                     # roc test: your expects, and TestHost tests
boink build --opt=size --specialize=yes --target=wasm32 --wasm-stack-size=1048576 --output=www/app.wasm app.roc
```

The last line is the production build of a web app with a hand-written `www/index.html`, which loads it with the runtime ([the steps](docs/DEVELOPING.md#release-bundles-and-using-them)). Without `--output`, `boink build app.roc` writes a deployable site into `dist/`: the shell, the boot, the hashed runtime and wasm, and `www/` ([the site](docs/GUIDE.md#the-site-of-a-web-build)). Use `boink new my-app --platform blitz` for a desktop app (`--platform=web|blitz|dvui|macos|android`); `--platform=android` makes an Android app ([the APK](docs/DEVELOPING.md#boink-new)).

## Platforms

One model, one set of handlers, several targets. Each has a recipe with the commands.

| Platform | What it is | Recipe |
|---|---|---|
| Web | WebAssembly in the browser: SPA, SPA behind basic-webserver, SSR with hydration | [docs/RECIPES.md](docs/RECIPES.md#1-spa-on-the-web-platform) |
| Blitz | Native desktop windows from the same HTML and CSS (Linux, Windows). The recommended desktop target | [docs/RECIPES.md](docs/RECIPES.md#5-desktop-on-blitz) |
| DVUI | A native GPU UI drawn with [DVUI](https://github.com/david-vanderson/dvui) | [docs/RECIPES.md](docs/RECIPES.md#6-desktop-on-dvui) |
| macOS | Native AppKit views on Apple silicon (macOS 15 or later) | [docs/RECIPES.md](docs/RECIPES.md#7-macos) |
| Android | Native Android views (Jetpack Compose) in an APK; `boink new my-app --platform=android` | [docs/DEVELOPING.md](docs/DEVELOPING.md#boink-new) |

> DVUI gets bug fixes only, no new features. For a new desktop app, use Blitz.

## Learn more

- [tutorial/](tutorial/README.md): the basics, then the web, then the desktop, one step at a time.
- [docs/GUIDE.md](docs/GUIDE.md): shared state, tasks, HTTP, storage, forms, routing, events, lazy lists, `{#await}`, `{#match}`, components and slots, plugins, editors.
- [docs/RECIPES.md](docs/RECIPES.md): how to deploy and test an app, platform by platform.
- [docs/TEMPLATES_DESIGN.md](docs/TEMPLATES_DESIGN.md): the `.boink` language and its rules.
- [examples/](examples/): runnable apps, from `counter/app.roc` to TodoMVC, a chat and a 100,000-row list.
- [CHANGELOG.md](CHANGELOG.md).

## The `boink` command

`boink` compiles your templates into a copy of the app in `.boink/<app>/`, runs `roc` on it and reports errors at the `.boink` lines. The app file defaults to `main.roc`; apps made by `boink new` use `app.roc`, so pass it.

| Command | What it does |
|---|---|
| `boink new DIR [--platform=web\|blitz\|dvui\|macos\|android] [--routes] [--urls=FILE]` | A new counter app from a template; `--routes` a routed app (web or Blitz) |
| `boink dev [--host=web\|blitz\|macos\|dvui] [--port=N] [--no-host-build] [build options] app.roc [-- app args]` | Build, serve or run, watch, and reload; a markup change needs no build and the model is kept. `--port` is the web server's (default 8788) |
| `boink check [options] [app.roc]` | Type-check with the templates compiled |
| `boink build [options] [app.roc]` | Build the app. Takes the options of `roc build`; a web app with no `--output` gets a site in `dist/` ([the site](docs/GUIDE.md#the-site-of-a-web-build)); `--check` makes the check build (render law on, for the browser tests), `--headless` builds a DVUI app on its headless platform |
| `boink test [options] [app.roc]` | `roc test` of the app and its modules |
| `boink run [options] [app.roc] [app args]` | Check, then `roc run` |
| `boink emit FILE.boink` (also `--out=DIR FILE.boink...`, `--app=app.roc FILE`) | Print the generated Roc of a template, or of a file a plugin claims |
| `boink explain [--json] FILE.boink` | The report of what boink derived for a template: each hole's reads and each handler's writes |
| `boink lsp` | The language server, on stdio |
| `boink plugin pin [app.roc]` | Write the `sha256` of each Exe plugin into `Build.roc` |
| `boink flavor ...` | Pick or make a build flavor of a platform ([docs/BUILD_FLAVORS.md](docs/BUILD_FLAVORS.md)) |
| `boink --version` | The version |

`check`, `build`, `test`, `run` and `dev` also take `--roc=PATH` (else `$ROC`, else `roc` on `PATH`), `--no-plugins` and `--verify-plugins` (plugins are in the [guide](docs/GUIDE.md#plugins)); every other option goes to roc.

## Contributing

Everything about the layout of the repository, building and testing it, the engine and the releases is in [docs/DEVELOPING.md](docs/DEVELOPING.md), with the steps of a release in [docs/RELEASING.md](docs/RELEASING.md). Run every build and test through the capped job wrapper:

### Capped jobs

On a machine that many sessions share, run each build or test through `scripts/job.sh heavy|medium [--timeout N] [--peak] -- <command>`. It holds a slot of its tier for the job's lifetime and runs the command in a `systemd-run --user --scope` with a memory cap, no swap and a time limit. The locks are in the main checkout's `.tmp/`, so the slots are shared by all worktrees. Exit 137 is a kill (the wrapper says whether the memory cap did it), and 124 is the timeout. `--peak` prints the scope's `memory.peak`. The log of a job has `[job] slot <lock> taken at <time>` when it gets its slot and `[job] ran N s` at the end, the run time on `CLOCK_MONOTONIC` without the slot wait. With `JOB_TIER=medium` (or `heavy`), `scripts/ci.sh` and `scripts/perf-record.sh` run each step through `job.sh` in that tier.

| Tier | Slots (locks in `.tmp/`) | MemoryMax | Swap | Timeout |
|---|---|---|---|---|
| heavy | 4: `heavy.lock` (the lock that `flock .tmp/heavy.lock` users take), `heavy2.lock`, `heavy3.lock`, `heavy4.lock` | 16G | 0 | 600 s at most |
| medium | 2: `medium1.lock`, `medium2.lock` | 6G | 0 | 600 s at most |

A job runs as medium when its measured peak is about 4 GB or less, so it has headroom under 6G. A build of the Roc compiler is always heavy. A job that needs more than 16G, such as a zig build of the Roc compiler itself, takes several slots with `scripts/job.sh --slots heavy=N[,medium=M] [--mem SIZE] -- <command>` (N from 0 to 4, M from 0 to 2): its MemoryMax is the sum of its slots (16G each heavy, 6G each medium) or a smaller `--mem`. It keeps the slots it gets while it waits for the rest, and only one such job gathers at a time (`.tmp/multi.lock`), so it is not starved and cannot deadlock. Do not hold one lock while waiting for another in a script of your own; use `--slots`. One step that cannot be split, such as a ReleaseFast compile of the Roc compiler, may take up to 1800 s with `--long`, and only with `--slots heavy=3` or `--slots heavy=4`; every other job has 600 s at most. Peaks measured with `--peak` (worktree with a cold Zig cache, `-Droc=tools/roc/roc`):

| Job | Peak | Tier |
|---|---|---|
| `zig build boink` (cold) | 2.1 GiB | medium |
| `zig build --build-file zig/boink/build.zig -Dtarget=x86_64-linux -Dcpu=baseline -Dstrip` (cold; the boink of package-blitz.sh, 119 s; for aarch64-macos.15.0, 1.0 GiB, 35 s, BK1) | 1.2 GiB | medium |
| ci step `boink-build` (tests/ci/boink_build_test.sh and gate_fixes_test.sh, read files only, about a second) | 11 MiB | medium |
| `roc check packages/core/main.roc` | 125 MiB | medium |
| `roc test packages/core/main.roc` (and `packages/html`) | 16 MiB | medium |
| `zig build boink-test` | 668 MiB | medium |
| `zig build plugin-host` (the plugin platform's host, cold 19 s) | 444 MiB | medium |
| ci step `plugin-e2e` (`zig build plugin-e2e`: the boink build, then tests/plugin/run.sh, about 20 s with boink built) | 1.6 GiB | medium |
| ci step `tutorial` (`scripts/tutorial-check.sh web`: `boink check`, `boink test` and `boink build` of the 21 basics and web lessons, and the README blocks and links; 98 s cold, with the boink and web host builds of a new worktree; 30 s warm) | 4.7 GiB cold (4993544192 B); 230 MiB warm | heavy |
| ci step `tutorial-desktop` (`scripts/tutorial-check.sh desktop`: the 6 Blitz lessons checked and built, never run; 148 s cold, with the Blitz host's cargo build, `scripts/blitz.sh host`; 8 s warm) | 5.3 GiB cold (5674024960 B); 555 MiB warm | heavy |
| `boink check` of an app with a `Build.roc` (examples/plugin_tpl): the plugin runner build, cold 2.8 s (an empty roc cache), 3.1 s (a new key, roc cache warm); a stored runner 0.18 s, 80 MiB | 155 MiB | medium |
| `zig build boink-lsp-test` (all of `tests/lsp/run.sh`) | 236 MiB | medium |
| `zig build boink-lsp-test-1` to `-3` (ci steps `boink-lsp-1` to `-3`, `--only boink-lsp` names the three: the broken-buffer sweep on every third template each, part 1 also the other checks of `tests/lsp/`; 35, 29 and 31 s at a load average of 7 to 9, where the one step took 472 to 547 s, LS1) | 160 MiB (part 1), 44 MiB (part 3) | medium |
| `zig build spec-native` | 457 MiB | medium |
| `zig build spec-web-build` (ci step `spec-web-build`: the 63 apps of the web specs and their mutants' specs, hydrate and the web runner; 83 s warm, 139 s in a new worktree, which also builds the web hosts and boink, at a load average of 4 to 6, SPW1) | 1627 MiB with an empty zig cache in a new worktree, about 1.6 GiB warm (SWB1, 2026-12-10) | medium |
| `zig build spec-web-apps -Dprebuilt-apps -Dprebuilt-spec-web` (ci step `spec-web-apps`: the 48 specs only, on the apps of `apps` and the runner of `spec-web-build`; 51 s at a load average of 5 to 9, 122 s at 10 to 13; 250 s when it built the apps itself, SPW2) | 373 to 380 MiB | medium |
| `zig build spec-web -Dprebuilt-spec-web` (ci step `spec-web`: the specs only, 87 s; 798 MiB when it built its apps itself) | 388 to 397 MiB | medium |
| `zig build spec-web-mutants-1` to `spec-web-mutants-7` (150 to 195 s each with 38 mutants in three parts, SP5e; 220 to 237 s with 43, SP5f; 266 to 279 s with 48, SP5g, then four parts; 314 to 353 s in four parts with 54, JF2, on a busy machine, so five parts since; 212 to 402 s in five parts with 81, XS1 and SA1, on a busy machine, so seven parts since; three mutant runners built at once; with `-Dprebuilt-spec-web` `spec-web-mutants-1` ran 158 s warm with 17 of the 117 mutants, SPW1; 199 to 243 s each, MUT1). Each mutant run is a scope of its own with `MemoryMax=1.5G` (`scripts/mutant-cap.sh`), outside the step's scope: 197 to 299 MiB, and a mutant that loops ends at its 1.5G cap (2026-12-10) | 2.6 to 2.7 GiB (parts 1 to 4, 2026-12-10, MUT1; 2.7 to 3.1 GiB before, with the mutant runs in the step's scope) | medium |
| `zig build e2e-web-1` to `e2e-web-7 -Dprebuilt-apps` (98 to 157 s each; `e2e-web-6` and `e2e-web-7` 122 and 119 s alone) | 1.1 to 1.7 GiB (`e2e-web-1` 1.7 GiB) | medium |
| `zig build e2e-templates-2` to `-4` (ci steps of the same names, the template browser tests of `scripts/boink-e2e.sh` but TodoMVC's, CI2b; 158, 188 and 140 s at a load average of 10 to 12) | 733, 452 and 465 MiB; 2.3 GiB with a cold build of the check host and boink | medium |
| `zig build web-apps` (all apps, one job; it was the ci step `apps` until CI6; 200 to 283 s warm, 260 to 318 s in a new worktree, which also builds the web hosts and boink, at a load average of 6 to 16) | 569 to 649 MiB warm; 2.0 to 2.3 GiB in a new worktree | medium |
| `zig build web-apps-1` to `-3` (ci steps `apps-1` to `apps-3`, `--only apps` names the three; a third of the apps each, CI6; in a new worktree at a load average of 6 to 9: 243, 191 and 111 s, part 1 with the cold build of the web hosts and boink; 157, 192 and 105 s in a second run) | 2.3 GiB (part 1, cold); 390 to 706 MiB | medium |
| `zig build test-roc` (135 s cold at a load average of 5 to 7; 1 s with roc's cache). Its largest part is `roc test --no-cache --specialize=yes tests/unit/main.roc`: 6.5 GiB on ad21f4bc, 7.2 GiB with TX1; 4.3 GiB without TestHostTests (WN1, which runs it in `test-roc-host`). A warm run that roc's cache answers takes about 1 s and 40 MiB, so a measure after a run is not the peak; cold here is an empty roc cache (`XDG_CACHE_HOME` a new directory). `scripts/ci.sh` runs it in a heavy slot also with `JOB_TIER=medium` (`HEAVY_STEPS`, TX1c) | 3.2 GiB cold (3392036864 B, WN1); 40 MiB warm | heavy |
| `zig build test-roc-host` (ci step `test-roc-host`: `roc test --specialize=yes tests/unit/TestHostTests.roc` alone; TestHost compiles again for each model type of its tests, so with the rest of tests/unit a cold run went past 16G, WN1; 152 s cold at a load average of 5 to 7) | 13.5 GiB cold (14459875328 B, WN1) | heavy |
| `zig build test-native` (64 to 78 s) | 1.1 GiB | medium |
| `zig build test-node -Dprebuilt-apps` (22 s; 228 to 335 s when it builds the apps) | 1.2 GiB | medium |
| `zig build e2e-native` (8 s) | 1.3 GiB | medium |
| `zig build release` (24 to 33 s with its check `scripts/release-stages.sh`; `scripts/release.sh` measured alone) | 770 MiB | medium |
| `zig build release-apps` (68 s) | 689 MiB | medium |
| ci step `release-dvui` (the DVUI bundles: the two host builds, `zig build release` into a scratch dist, `scripts/release-dvui.sh 0.0.2` and `check`, and the mutants of `tests/release/dvui_mutants/run.sh`, each in a job of its own; 304 s in all with the hosts built, `CI_PEAK=1`) | 1.6 GiB (`zig build release`; `release-dvui.sh` 376 MiB, its `check` 441 MiB, a mutant 0.39 to 1.7 GiB) | medium |
| ci step `release-tools` (`scripts/release-tools.sh build-one` for x86_64-linux, aarch64-linux, x86_64-windows and aarch64-macos, one job each, cold 64 to 152 s; then `tests/release/tools_test.sh`, 290 MiB) | 920 MiB to 1.4 GiB | medium |
| ci step `release-boink-tool` (`zig build boink-tool-host`, cold 69 s; then `tests/release/boink_tool_test.sh`, 250 MiB) | 5006 MiB with a cold host (CAP1, 2026-12-10; 4721 MiB in RC33) | heavy |
| ci step `browser-env` (`tests/browser-env/run.sh`; 138 to 243 s, four Roc builds) | 996 MiB to 1.0 GiB | medium |
| ci step `jfb` (`scripts/jfb.sh ci`: the tables of the two READMEs compared with the newest run file, the harness fetched, the entry built, `isKeyed` and the smoke run; 45 s with the web hosts and boink built; `scripts/jfb.sh build` alone in a new worktree, which also builds them, 81 s) | 1.1 GiB; 2.4 GiB for the build in a new worktree | medium |
| `scripts/jfb.sh table --readme --from FILE` (the tables of a run file; under 1 s) | 16 MiB | medium |
| `zig build dvui-check` | 395 MiB | medium |
| `zig build spec-dvui` | 1.3 GiB | medium |
| `zig build spec-dvui-1`, `spec-dvui-3` (the specs of every third app; 145 and 128 s on nightly-2026-11-30-67e986d) | 486 and 494 MiB | medium |
| `zig build spec-dvui-mutants` (5 mutants; 140 s) | 352 MiB | medium |
| `zig build dvui-tpl` | 1.3 GiB | medium |
| `zig build macos-engine-test` | 265 MiB | medium |
| ci step `macos-linux-spec` (`zig build macos-linux-spec`: the macOS specs on the Linux test host and their mutants; 145 to 163 s warm; 514 MiB warm, about 5 GiB with a cold boink and test host, so `HEAVY_STEPS`, TI1) | 5 GiB cold | heavy |
| ci step `grammar` (`editors/tree-sitter-boink/test/run.sh`; under a second) | 26 MiB | medium |
| ci step `vscode` (editors/vscode: `npm ci`, check, test, the grammar tests, the VSIX, `tests/release/vscode_test.sh`; six jobs, 4 to 6 s with the npm cache warm) | 50 to 533 MiB (`npm ci` the most) | medium |
| `zig build spec-blitz` (Blitz host already built; 264 to 466 s, so ci runs it in two parts) | 3.2 GiB (3.9 GiB when it rebuilt the spec flavor of the host crate) | medium |
| `zig build spec-blitz-1` to `spec-blitz-3` (Blitz host already built; the specs of every third app; 103 to 136 s each warm at a load average of 6 to 8, 185 s in a new worktree with the spec flavor built, SB1) | 1.4 to 2.0 GiB warm; up to 3.9 GiB in a new worktree | medium |
| `zig build spec-blitz-mutants-1`, `spec-blitz-mutants-2` (Blitz host already built; 93 and 103 s warm, 20 and 19 of the 39 mutants, SB1) | 1.4 to 1.6 GiB | medium |
| ci step `blitz-window` (Blitz host already built, as for the next four; 87 to 114 s) | 1.1 GiB | medium |
| ci step `blitz-windows` (9 to 16 s) | 1.3 GiB | medium |
| ci step `blitz-dev-window` (76 to 115 s; the peak with a rebuild of a host flavor, 1.2 to 1.7 GiB warm) | 2.0 GiB | medium |
| ci step `blitz-a11y` (52 to 71 s) | 1.2 GiB | medium |
| ci step `blitz-wayland` (33 to 38 s) | 570 to 583 MiB | medium |
| ci step `blitz-window-wayland` (108 to 109 s) | 666 to 815 MiB | medium |
| ci step `blitz-windows-wayland` (8 s) | 495 to 903 MiB | medium |
| ci step `blitz-dev-window-wayland` (74 s) | 1.3 GiB | medium |
| `zig build dvui-test-engine` (`scripts/ci.sh` runs it in a heavy slot also with `JOB_TIER=medium`: `HEAVY_STEPS`, GF1) | 4.5 GiB | heavy |
| `scripts/blitz.sh host` (cargo build of the Blitz host; ci step `blitz-host`, always in a heavy slot; 165 s in a new worktree, SB1) | 5.0 to 5.3 GiB | heavy |
| `scripts/blitz.sh host-deps` (every dependency of the Blitz host, `scripts/cargo-deps.sh`; the first job of ci's `blitz-host`, then `scripts/blitz.sh host` builds the host crate and the engine: cold 216 s and 20 s at a load average of 25, against 186 s in one job; warm 0 and 1 s, CI7) | 5.1 GiB cold; 734 MiB for the `host` after it | heavy |
| `scripts/package-blitz.sh build host-deps`, then `host` (dist profile; cold 102 to 128 s, then 142 s for the fat LTO of the host crate, against 263 s for one host in one job; warm 0, 0, 1 s, CI7) | 5.6 GiB for host-deps, 2.6 GiB for a host crate | heavy |
| `scripts/blitz.sh cross-deps TRIPLE`, then `cross TRIPLE` (ci's `blitz-cross-*`, two jobs, CI7; cold aarch64-unknown-linux-gnu 235 s and 31 s, x86_64-pc-windows-gnullvm 136 s and 60 s; warm 1 and 7 s) | 4.1 to 5.0 GiB for cross-deps (heavy slot in ci); 1.2 to 1.4 GiB for cross | heavy |

`zig build test` is the four parts `test-roc`, `test-native`, `test-node` (CI4) and `e2e-native` (the TestHost programs of `tests/native`, SP5h), the browser suite is the parts `e2e-web-1` to `e2e-web-7` (CI5), and the Blitz specs `zig build spec-blitz` are the parts `spec-blitz-1` to `spec-blitz-3` (the specs of every third app each; two parts since SP5k, three since SB1): `scripts/ci.sh` runs each as its own step, after the steps `apps-1` to `apps-3` (`zig build web-apps-1` to `-3`, a third of the apps each, CI6; `apps` names the three in `--only` and `--skip`), with `-Dprebuilt-apps` when all three passed, so a part does not build the apps again. A run of e2e-web parts without `apps` (`--only e2e-web-2`) runs the three too, as jobs of their own before them: a part that built the apps in its own job reached the 600 s cap under load (ET1). Only `--skip apps` (or of one of its parts) leaves the build to each part. `scripts/ci.sh` times each step on `CLOCK_MONOTONIC`, so a suspend does not count; the time includes the wait for a slot. With `JOB_TIER`, the line of a step also shows its jobs' own time, `(ran N s)`, the slot wait excluded: the sum of the `[job] ran` lines of its log (CT1). `results.tsv` keeps the time with the wait. A step that builds the Blitz host when it is stale (`spec-blitz` and its parts, `spec-blitz-mutants-*`, the `blitz-test-*` parts, the Blitz window steps) is heavy unless `scripts/blitz.sh host` ran first. So `scripts/ci.sh` runs the step `blitz-host` before them also when they are wanted without it (`--only spec-blitz-2`), as a job of its own in a heavy slot, also with `JOB_TIER=medium`: a part that built the host in its own job reached the 600 s cap (SB1). When `blitz-host` fails, those steps fail without a run. Only `--skip blitz-host` leaves the build to each step. In the same way, `spec-web` and the parts `spec-web-mutants-1` to `-7` run on what the step `spec-web-build` built (`scripts/spec-web.sh --build`: the apps of their specs, hydrate and the web runner, into `.tmp/spec-web-build`), with `-Dprebuilt-spec-web`, and `scripts/ci.sh` runs `spec-web-build` before them also when they are wanted without it (`--only spec-web`), as a job of its own: `spec-web`, which built its apps in its own job, reached the 600 s cap under load before a spec ran (SPW1). When `spec-web-build` fails, those steps fail without a run; a run whose build is missing or stale fails at once and builds nothing. Only `--skip spec-web-build` leaves the build to each step, and `zig build spec-web` alone still builds first. `spec-web-apps` runs on both builds, the apps of `apps` and the runner of `spec-web-build`, so a run of it runs both steps first, and it fails without a run when either failed (SPW2); a run whose apps are stale (their stamp, `build/OPT/web-apps.stamp`, is not the tree's) fails at once. That stamp is written by `zig build web-apps` or, after the parts, by `zig build web-apps-stamp` (the last part's job in `scripts/ci.sh`), and only when the stamp of each part (`web-apps-N.stamp`) is the tree's. A job that is not in the table runs as heavy with `--peak` until its peak is known.

## License

Boink is released under the Universal Permissive License 1.0 ([LICENSE](LICENSE)); third-party code and its licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
