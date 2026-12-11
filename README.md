# Boink

Boink, the Shpadoinkle architecture in Roc.

> **Frozen: the DVUI desktop platform.** As of 2026-11-21 the DVUI platform (`platforms/dvui`, `packages/dvui`, `docs/dvui`) gets bug fixes only, no new features. The web platform is not affected.
> It is superseded by the Blitz platform (`platforms/blitz`).
> It is kept as a working reference and fallback.
> What was left to do: [docs/gpu/DVUI-FROZEN.md](docs/gpu/DVUI-FROZEN.md).

The [Shpadoinkle](https://shpadoinkle.org/concepts) UI model in [Roc](https://roc-lang.org) for the browser. A view is a pure function of one model, and an event handler is a continuation (`Model -> Model`). There is no `Msg` type and no `update` function to write.

It runs on the Boink block platform (`platforms/web/`), which updates only the DOM nodes that changed.

For native desktop apps there is the Blitz platform (`platforms/blitz`), which takes the same HTML views and CSS: [docs/RECIPES.md](docs/RECIPES.md#5-desktop-on-blitz), recipe 5. The DVUI platform (native Linux apps, a GPU UI drawn with DVUI: [docs/dvui/README.md](docs/dvui/README.md)) is frozen (above). The design is in [docs/BOINK_SIGNALS.md](docs/BOINK_SIGNALS.md), and the layers in [docs/BOINK_LAYERS_AND_TEMPLATES.md](docs/BOINK_LAYERS_AND_TEMPLATES.md).

The block platform has three layers, each its own Roc package:

| Layer | Directory | Release name | Header alias | Content |
|---|---|---|---|---|
| 1, block runtime | `platforms/web/` | `roc-boink-web` | `pf` | Template lowering, hosted effects, the Zig host (`targets/wasm32/host.wasm`), `www/runtime.js` |
| 2, core | `packages/core/` | `roc-boink-core` | `core` | `View` (the view IR and its static render), `Lift` and `Lens` (typed lifting), `Ctx` and `Await` (effects), `Out`, `Attr`, `TestHost` (pure test backend) |
| 3, HTML frontend | `packages/html/` | `roc-boink-html` | `html` | `Html`: `el`, `text_of`, `on_click`, `each`, `focus`, subscriptions |

The platform and `html` depend on `core`. An app depends on all three, with the same `core` path or URL, so all of them see one nominal `View` type. The release name is the name of a bundle in a release (`urls.txt`, `CHANGELOG.md`); the header alias is the short name an app header gives it (Roc aliases cannot contain `-`).

Ways to deploy an app with these layers (SPA, a SPA served by basic-webserver, SSR with hydration, desktop with Blitz or DVUI, macOS, tests): [docs/RECIPES.md](docs/RECIPES.md).

The steps of a release (bundles, platforms, boink archives, tag, GitHub release, checks): [docs/RELEASING.md](docs/RELEASING.md).

## Layout

| Path | Content |
|---|---|
| `platforms/web/` | Layer 1, the block platform: `main.roc`, `Template.roc`, `Host.roc`, the Zig host (`host/`), `www/` (`runtime.js`, dev server), `law/` (render law check on and off) |
| `packages/core/` | Layer 2 package: `View`, `Lift`, `Lens`, `Ctx`, `Await`, `Out`, `Attr`, `TestHost` |
| `packages/html/` | Layer 3 package: `Html` |
| `examples/` | Apps on the block platform. A file (`counter.roc`) or a directory with `app.roc`, optional `www/` and `tests/` (`todomvc/`, `shared/`) |
| `tests/unit/` | Expects that need both packages (TestHost checks of `Html` views, TodoMVC, shared state). Not released |
| `tests/e2e/` | Browser tests of the examples (`run.roc`, `Browser.roc`, `*_test.roc`) |
| `hostlib/` | Host code of the block host, and the engine the hosts share (`hostlib/engine/`). See [hostlib/README.md](hostlib/README.md) |
| `experiments/` | Design prototypes |
| `licenses/` | Licences of code taken from other projects: [Joy](licenses/joy/README.md) |
| `scripts/` | `fetch-tools.sh` (toolchain), `roc-build-app.sh`, `e2e-web.sh`, `bench.sh`, `prerender.mjs` (used by the build), `release.sh` (release bundles), `release-platforms.sh` (the desktop platforms as URL platform bundles), `release-apps.sh` (apps on the bundles alone) |
| `build.zig` | Builds the hosts, the apps, and runs the tests |

## Setup

Requirements: Linux (x86_64 or arm64), `curl`, `python3` with PyYAML (`sudo apt install python3-yaml`), Node 22 or later. `npm` for the browser suite only. `xvfb`, `weston`, `bubblewrap`, `dbus-daemon` and `mesa-vulkan-drivers` (`sudo apt install xvfb weston bubblewrap dbus-daemon mesa-vulkan-drivers`) for the Blitz platform's window checks (`blitz-window`, `blitz-windows`, `blitz-dev-window`, `blitz-a11y`, `blitz-wayland`, `blitz-window-wayland`, `blitz-windows-wayland`, `blitz-dev-window-wayland`, and the window check of `blitz-release-smoke`): they run on a hidden display (`scripts/hidden-display.sh`: a bubblewrap sandbox with software Vulkan and Xvfb, or for `blitz-wayland` and the steps that end in `-wayland` weston, a Wayland compositor that runs without a screen, with no X server in the sandbox), so no window opens on yours; without one of these the steps are skipped (without `weston`, the four Wayland steps; without `xvfb`, the other four, and the window check of `blitz-release-smoke`, whose output and pass note then say `skipped (not passed)` and why). `blitz-a11y` and the Wayland steps also need `at-spi2-core` and `gir1.2-atspi-2.0`. Each window step names the windowing system of every window it opened, and fails when one is not on its own (X11 or Wayland). On Wayland two checks cannot run, and the pass note of `blitz-window-wayland` names them: Enter on a link (weston's headless backend has no keyboard) and a window closed while openers run (only the compositor closes a window); both run on X11.

```sh
scripts/fetch-tools.sh    # Zig 0.17.0, Roc nightly 2026-11-30-67e986d (from .roc-version), Playwright 1.64.0 and Chromium into tools/
```

## Editors

`boink lsp` is the language server of `.boink` files: diagnostics as you type, a `roc check` on save mapped to the `.boink` lines, completion, hover and go to definition ([docs/TEMPLATES_DESIGN.md](docs/TEMPLATES_DESIGN.md) 12.2). Each release has editor plugins of its own version:

- **VS Code**: `boink-vscode-VERSION.vsix` from the release (`code --install-extension boink-vscode-0.0.2.vsix`). Highlighting of HTML, Roc holes and scripts, blocks, directives and CSS; the language server; outline and folding. It runs `boink.path` when set, else the boink of its own release, downloaded once from the release and checked against its SHA-256 (`boink.version`: `"latest"` or a tag picks another), else `boink` on `PATH`. Source and settings: [editors/vscode](editors/vscode/README.md).
- **Zed**: `editors/zed` (`zed: install dev extension`), with the tree-sitter grammar `editors/tree-sitter-boink`. It runs `lsp.boink.binary` when set, else `boink` on `PATH`, else the boink of its own release, downloaded once.

## Build and test

| Command | Result |
|---|---|
| `tools/zig/zig build` | The web hosts into `platforms/web/targets/` |
| `tools/zig/zig build web-apps` | Every app of `examples/` to wasm, into `build/<opt>/` |
| `tools/zig/zig build test` | Roc expects (packages, block platform), Zig unit tests, keep-test, the TestHost programs, the allocator tests (`tests/alloc/`, through the wasm driver `hostlib/test/alloc_driver.zig`) |
| `tools/zig/zig build test-roc`, `test-native`, `test-node`, `e2e-native` | The four parts of `test`, one CI step each: the roc expects; spec-native, the scripted task tests, the Zig unit tests and the allocator tests; keep-test (the web platform's keep in Node); the TestHost programs of `tests/native` (await blocks, the await swap test, task logic; no browser) against their `.expected` goldens |
| `tools/zig/zig build e2e-web` | The Boink browser suite in headless Chromium |
| `tools/zig/zig build e2e-web-1` .. `e2e-web-7` | The seven parts of the Boink browser suite (`tests/e2e/parts.txt`, one CI step each). A new test needs a line there |
| `scripts/react.sh check`, `update` | The counts of the specs' `expect-react` checkpoints against their records, `DIR/NAME.react` beside each spec (`docs/BOINK_SPECS.md` 17.5). Every spec gate ends with `check`, which prints one line per changed count. A change that moves a count runs `update`, which writes the record and prints the changes, and commits the record in the same commit |
| `tools/zig/zig build bench` | js-framework-benchmark operations on the block host. Same port as `e2e-web`: do not run both at once |
| `tools/zig/zig build release` | Bundles `roc-boink-core` (`packages/core`), `roc-boink-html` (`packages/html`), `roc-boink-html-widgets` (`packages/ui`) and `roc-boink-web` (the web platform: one bundle with the release, check and dev platforms) into `dist/<version>/` (see [Release](#release)) |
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
| `zig build test-roc` (23 to 35 s; 1 s with roc's cache). Its largest part is `roc test --no-cache --specialize=yes tests/unit/main.roc`: 6.5 GiB on ad21f4bc, 7.2 GiB with TX1. A warm run that roc's cache answers takes about 1 s and 40 MiB, so a measure after a run is not the peak. `scripts/ci.sh` runs it in a heavy slot also with `JOB_TIER=medium` (`HEAVY_STEPS`, TX1c) | 7.2 GiB cold; 40 MiB warm | heavy |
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

## Boink block platform

`boink/` is a Roc platform for Boink apps. The view is a value, `view : View(Model)`, built one time. Holes such as `text_of(|m| m.name)` read the model, and handlers such as `on_click(|m| ...)` are `Model -> Model`. After a handler, the Zig host calls only the holes of the scopes the write can reach and writes only the DOM nodes that changed, as in Solid and Svelte 5. There is no virtual DOM diff.

`examples/counter.roc`, the smallest app:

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

Every platform takes this shape, `main : App(Model)` (core's `App`): the web, Blitz, DVUI and macOS platforms, and the test-only spec platform. `App` has `init!` and `view`, and the optional fields `ops` (a template app's op list, which boink generates), `keep` (the model kept over a rebuild in dev mode) and `dev` (written by `boink dev` only). A platform reads an optional field with `main.?ops`, and the compiler drops the code of a field the app does not give. DVUI lowers `view` (its dev build draws from `ops` and reads `keep`); macOS draws from `ops` and reads `keep` and `dev` in a dev build. `scripts/migrate-app-main.py FILE...` rewrites an old header `app [Model, init!, view(, ops)(, keep)]` to this form. Per platform: [docs/BUILD_FLAVORS.md](docs/BUILD_FLAVORS.md).

`examples/counter.roc` names only `core` and `html`, so it builds under the release URLs as it is, once its three header paths are the URLs of `header.roc`. The examples and test pages that name a package no release holds build in a checkout only: `examples/ssr` (`site`, the local `examples/ssr/lib`), `examples/plugin_tpl` and `examples/docs_md` (`plugin`, `md`), and the test pages that import `spec`.

| Command | Result |
|---|---|
| `tools/zig/zig build web-apps` | Builds `examples/` into `build/<opt>/` |
| `node platforms/web/www/serve.mjs 8788 speed` | Dev server, run from the repo root. Then open <http://localhost:8788/counter/> |
| `tools/zig/zig build e2e-web` | The Boink browser suite. Each test checks the render law (live DOM equals `View.render(view, model)`) |

### Shared state

State that many components use lives in the `shared` field of the model. A composable is a module with a state type, actions and views typed on any model or part with its field in `shared`; components import it, and no parent passes it down (as Vue 3 composables). `Html.focus_shared` and `Html.each_shared` mount a component whose part is `Html.Shared(Local, Shared)`: its own state and the shared state. An `each_shared` list refreshes all its items when the shared state changes, after any write. Guide: [docs/BOINK_SHARED_STATE.md](docs/BOINK_SHARED_STATE.md). Example: `examples/shared/` (composables `Auth.roc` and `Cart.roc`).

### Tasks

A handler can start an `Io` task: direct-style code that waits in place (JSPI, `WebAssembly.Suspending`) and changes the model with `io.write!`. In a browser without JSPI, an app with tasks does not start (`mount` rejects); an app without tasks needs no JSPI. `Html` has the same task handlers as `Dvui`, the DVUI platform's vocabulary, with the same types, so the code ports unchanged ([docs/dvui/CONCEPTS.md](docs/dvui/CONCEPTS.md) explains tasks; [docs/gpu/DESIGN.md](docs/gpu/DESIGN.md) 5.1 and 5.2 give the rules):

| Handler | Meaning |
|---|---|
| `on_click_run(pending, task!)` | A click writes `pending` at once, then starts `task!`, owned by the element's block (canceled when its `show` hides or its item is removed) |
| `on_click_latest(key, pending, task!)` | The same, and a new click cancels the running task under `key` first |
| `on_input_latest(key, pending, task!)` | Each input writes `pending` with the value and restarts the task: search as you type. An older response never overwrites a newer one |
| `on_submit_run(pending, task!)` | The submit of a `form` (no page load), with the value of its first text field |
| `task(name, task!)`, `effect(key, task!)`, `load(key, lens, load!)` | View nodes: a task that runs while the node is mounted, one restarted when `key(model)` changes (one template for all keys; it writes in the label scope around it), a `Remote` kept loaded |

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

`pf.Task` (structured concurrency) and `pf.WebSocket` have the same API on the web, Blitz and DVUI platforms, so task code that uses them compiles for each:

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

### Windowed lists

A windowed list mounts only the rows in view of its scroll box, plus an overscan, between a top and a bottom spacer. Use it for long lists (10,000 rows and more). In a `.boink` template, add `window={win}` after the key of an `{#each}`:

```
<input bind:value={query} />
<div style="height: 240px; overflow-y: auto">
	{#each contacts.keep_if(|c| c.name.contains(query)) as c (c.id) window={win}}
		<div class="row" style="height: 24px" onclick={|_| sel = c.id}>{c.name}</div>
	{:else}
		<p>No contacts</p>
	{/each}
</div>
```

| Part | Rule |
|---|---|
| The window field | A model field (or field path) of type `Lift.Window`, one for each windowed list. Set it in `init!`: `Html.list_window(row_px, box_px)` on web, `Mac.list_window(rows)` on macOS, `Lift.window(row, height)` on DVUI |
| Place | The each is the only child of its scroll box. In a table (`div > table > tbody > {#each}`) the box is the `div` |
| A scroll | The box sends `scroll`; the generated handler writes only the window field (mode 4). The rows that stay keep their nodes, and their holes are not called |
| Focus | On web, the row that has the focus stays mounted while it is out of view |
| `keep_if` | `{#each xs.keep_if(f) ...}`: the window counts the kept items. Each spacer and keys hole runs the filter once over the list, so a scroll costs 4 passes over the list on web and 3 on macOS (214 us for each scroll event at 10,000 rows with a `contains` filter, native) |
| Rows | Give the rows one height and set `row` to it. With other heights the spacers are approximate |
| Transitions | A scroll plays no intro, outro or FLIP. After a model write, the rows that stay mounted slide to their new places when the row has `animate:flip` (`Html.animate` in L3). A row that a model write pushes out of the window or pulls into it, and that stays in the list, plays no outro or intro; a row inserted or removed inside the window plays its intro or outro, local or `\|global`. On macOS a row of a `list` takes the table row kinds, `in:row_fade`, `row_slide` (a direction) and `in:row_gap`, which the table plays with `insertRows` and `removeRows` and its own row animation; a layer kind on such a row is a boink error that names the row kind, and FLIP is not on rows. A stack whose `{#if}` branch changes takes `transition:swap={{ kind: Push(Left) }}` (or `Fade`, `MoveIn(edge)`, `Reveal(edge)`; `duration`, 250 ms by default): the old children go and the new come as one `CATransition` on the stack's layer, a fade under Reduce Motion unless `\|always`. A child of a `<vstack>` or `<hstack>` takes `in:disclose` and `out:disclose` (`duration`, 250 ms by default): the stack opens and closes its place with its layout animated, so the neighbours move, and the child shows and goes at once under Reduce Motion unless `\|always`; `slide` scales the layer and keeps the place. `fly`, `slide`, `scale` and `between` take `timing: Spring({ mass, stiffness, damping })` for a `CASpringAnimation`, which lasts its settling time. The known differences (docs/ANIMATION_DESIGN.md 4.7): a row moved from or to a far place, a sort, and some mixed batches at an edge play as new or removed rows |
| Not in version 1 | `select=` with `window=` (read the selection as an outer field), a windowed each in a component or in another `{#each}`, an index with `keep_if` |

| Target | Window mode | What it mounts | Who writes the window |
|---|---|---|---|
| html | `lift` | the rows in view and an overscan, between `div` spacers (`tr` in a table), sizes in px; fillers keep the row stripe | the scroll handler on the box, the focus handlers on the row |
| macos | `lift` | the rows in view and an overscan, between `list-gap` elements with a row count (no px, no fillers, no focus handlers) | the scroll handler on the `list` |
| dvui | `host` | every row: a plain keyed each that the DVUI host culls when it draws (in a `scroll`, 64 rows and more) | nothing: the field keeps its value from `init!` |

| Error | When |
|---|---|
| `EACH` | `window={}` is empty or not closed, or a second `window=` |
| `WINDOW` | the path is not a model field path; the each is in a component or in another `{#each}`; `select=` with `window=` |
| `WINDOW TYPE` | the script declares the field type and it is not a window type (`Lift.Window`, `Html.ListWindow`, `Mac.ListWindow`) |
| `WINDOW PLACE` | the each is not the only child of its parent, or the parent is not an allowed scroll box (macOS: a `list`; DVUI: a `scroll`, `column` or `row`) |
| `WINDOW ITEM ROOT` | on web, the item is not one element (it gets the focus handlers) |

Examples: `examples/contacts_tpl` (10,000 contacts, a search filter, a selection and a detail pane; `examples/macos/contacts_tpl` is the macOS twin), `examples/window_tpl` (100,000 rows). The L3 form is `Html.each_window` (`Mac.each_window` on macOS). Design and rules: [docs/TEMPLATES_DESIGN.md](docs/TEMPLATES_DESIGN.md) 5.13.

### Promises: `{#await}`

An await block shows a pending part while a task runs, then the part for its result. In a `.boink` template, write the task after `{#await`, and the parts after `{:then}` and `{:catch}` (from `examples/search_tpl`):

```
{#await |io| search!(query, retry, io)}
	<p>Searching {query}</p>
{:then hits}
	<p>{hits}</p>
{:catch err}
	<p>{Str.inspect(err)}</p>
	<button onclick={|_| retry = retry + 1}>Retry</button>
{/await}
```

| Part | Rule |
|---|---|
| The task | `\|io\| ...` of type `Io({}) => Try(v, [Canceled, ..e])`. It reads its inputs when it starts (the model, and in an `{#each}` item the item), and it cannot write the model |
| The parts | The text before `{:then}` is the pending part. `{:then v}` shows for `Ok(v)`, `{:catch e}` for any `Err(e)` but `Canceled`. Each part may be empty or left out. `v` and `e` are constants in their part |
| The short form | `{#await t then v}...{/await}`: no pending part |
| The key | By default, the model fields that the task reads. A write to one of them cancels the running task, shows the pending part again and starts a new task. `key={e}` (a `Str`) sets the key: `{#await t key={"${id}/${retry}"}}` |
| Cancel | A new key, a hidden `{#if}` branch or a removed `{#each}` item cancels the task and its `io.run!` children. A canceled task settles nothing. This cancel, not the render law, guards against a stale settle |
| The settle | The host replaces the pending part with the settled part, and calls only the holes of that part |
| Sets of a settled part | A write calls only the holes of a settled part that read the field it writes: boink writes the read and write labels into the part's view (AW5) |
| Retry | Read a counter in the task or in `key=`, and increment it in `{:catch}` (as above) |

| Limit | Plan row |
|---|---|
| In a settled part, the attribute holes of one element share one read set (the union). Each text hole has its own set, and a handler its write set (AW5) | - |
| The parts of an L3 `Html.await` read all, unless the app puts a `Lift.scope` in the part | - |
| An `{#each}` over a part value (`{:then hits}`, `{#each hits as h (h.id)}`) is read-only: a write to the item, `bind:`, `select=` and a handler with a `Ctx` parameter in the item are the error `AWAIT EACH` (AW6.4) | - |
| In a component on html (AW6.3, `examples/comps_tpl`) and on DVUI (AW6.3d, `examples/dvui_tpl/cards`): the task may read the component's state and props, and each use starts its own task. A component's parts read all: the label scope of the use's place gives their labels | AW6 |
| A task that reads an `{#each}` item works in the op list (AW6.2), in an `{:then}` or `{:catch}` part (AW9.2, `examples/rows_tpl`) and on DVUI (AW9.3); not in macOS templates (`AWAIT TARGET`). DVUI templates have it (AW6.1a, [docs/dvui/TEMPLATES.md](docs/dvui/TEMPLATES.md)) | AW6 |

The L3 form is `Html.await(key, task!, pending, then, catch)` (`View.await`). Examples: `examples/search_tpl` (template), `examples/settles.roc` (L3). Design and rules: [docs/TEMPLATES_DESIGN.md](docs/TEMPLATES_DESIGN.md#43-blocks-and-directives) 4.3, [docs/BOINK_TASK_WRITES.md](docs/BOINK_TASK_WRITES.md#4-promises-in-templates-await) 4, results [AW2](docs/BOINK_TASK_WRITES.md#aw2-result-the-await-block-in-the-engine-and-the-hosts) and [AW3](docs/BOINK_TASK_WRITES.md#aw3-result-await-in-boink). Plan rows: [docs/BOINK_CONSOLIDATE.md](docs/BOINK_CONSOLIDATE.md) AW5, AW6.

### Variants: `{#match}`

A match block shows one case for each tag of a tag union. In a `.boink` template, write the value after `{#match`, and each case after `{:case}`. The pattern is a Roc pattern (from `examples/match_tpl`):

```
{#match st}
	{:case Loading}
		<p>loading</p>
	{:case Loaded(title, rows)}
		<h1>{title}</h1>
		<input bind:value={title} />
		{#each rows as row (row.id)}
			<li><input type="checkbox" bind:checked={row.done} />{row.label}</li>
		{/each}
	{:case Failed(msg)}
		<p>{msg}</p>
{/match}
```

| Part | Rule |
|---|---|
| The cases | `{:case P}` or `{:case P if c}`. `P` is a Roc pattern: a tag with its arguments, `_`, or `A \| B`. The first case that matches shows. The match must cover every tag: Roc reports a missing tag (`non exhaustive match`) at the `{#match}`, and a case that can never match (`redundant pattern`, a warning) at its `{:case}` |
| The payload names | A name in a pattern is in scope in the guard and the body of its case. A hole reads it. When the case changes, the host mounts the new case. A write that keeps the case mounts nothing: a payload write (`title = ...` in the case) calls only the holes that read that payload |
| Writes | A name bound directly as a tag argument of a match on a model path (`title` and `rows` in `{:case Loaded(title, rows)}`) is writable: a handler, `bind:` and the items of an `{#each}` over it write into the tag. Another name (in an or-pattern, an `as` name, a record or list pattern, a match on an expression) is read-only: a write is the error `MATCH WRITE` |
| Items | An `{#each}` over a payload keeps its keys. A write to one item calls the holes of that item only, and no key hole |
| A `Ctx` parameter (`\|_, ctx\|`) | Not in a handler of an item of an `{#each}` over a payload (`MATCH EACH`). Use it in a handler outside that `{#each}` |
| Errors | `MATCH` (no value, content before the first `{:case}`, a part other than `{:case}`, a case with no pattern), `MATCH ELSE` (`{:else}` in a match: write `{:case _}`), `MATCH WRITE`, `MATCH EACH`, `NAME CLASH` (a payload name with the name of a field or of a template name) |

The targets: html (web and Blitz), DVUI and macOS. Design and rules: [docs/TEMPLATES_DESIGN.md](docs/TEMPLATES_DESIGN.md) 4.

### Components: bindable props

A component is a `.boink` file with `<script lang="roc" component>`. It declares its bindable props in `Binds` and its value props in `Props`:

```
<script lang="roc" component>
Binds : { count : I64, step : I64 }
Props : { label : Str }
</script>

<b>{label}: {count}</b><button onclick={|_| count = count + step}>+</button>
```

A use binds each bindable prop to a path of its own state with `bind:name={path}`, and gives each value prop a value:

```
<Counter bind:count={total.count} bind:step={total.step} label="Total" />
{#each items as item (item.id)}<Counter bind:count={item.n} bind:step={step} label={item.name} />{/each}
```

| Part | Rule |
|---|---|
| A bind | A path: a field of the model or of an item, with fields after it. The component reads and writes it by its name. Each bind can come from a different place |
| A record bind | A component that works on a record as a whole takes one bind of the record type (`Binds : { c : Counted }`, `<Card bind:c={a} />`) |
| Types | A parent that stores the bound fields together can use the type `Counter.Binds` for them |
| Writes | A write in the component calls only the holes that read the path of that bind, also in a component in a component and in slot content |
| Errors (`COMPONENT PROP`) | A `bind:` that is not in `Binds`, a value prop given with `bind:`, a bindable prop given as a value, and a bindable prop that the use does not bind. A bind of the wrong type is roc's type error, at the tag of the use |

### Component children: slots

A use of a component can give it content. The component shows the content in its slots. In the component, `{@render name()}` is the slot `name`: a required slot, so every use gives it content. `{#render name()}{:else}...{/render}` is an optional slot with a fallback. At the use, the markup between the tags is the slot `children`, and a `{#snippet name()}` between the tags is the slot `name`.

`Card.boink` (a component):

```
<section class="card">
	<h2>{#render header()}{:else}<b>{title}</b>{/render}</h2>
	{#if open}{@render children()}{/if}
</section>
```

A use of it:

```
<Card bind:open={card.open} title="Tasks">
	{#snippet header()}<i>{name}</i>{/snippet}
	<div><button onclick={|_| n = n + 1}>+</button> {n}</div>
</Card>
```

A slot can take arguments. The component gives them in the render, and the snippet at the use takes them as parameters:

```
<!-- Items.boink -->
<ul>{#each items as it (it.id)}<li>{@render row(it)}</li>{/each}</ul>

<!-- a use -->
<Items bind:items={list}>
	{#snippet row(item)}<b>{item.name}</b> {n}{/snippet}
</Items>
```

| Part | Rule |
|---|---|
| Names in content | Content uses the names of the template that writes it: its fields, its `{#each}` items and constants around the use, and the parameters of its snippet. The fields and props of the component are not in scope. A handler in content writes the fields of the template that writes it |
| `children` | The markup between the tags of the use that is not a `{#snippet}`. With arguments, write it as `{#snippet children(x)}` |
| A named slot | `{#snippet name(params)}...{/snippet}` between the tags. Each slot is given one time at most |
| A required slot | `{@render name()}` in the component. A use that gives no content for it is an error at the use |
| A fallback | `{#render name()}{:else}fallback{/render}` in the component makes `name` optional: the `{:else}` part is shown when the use gives no content for `name`, as in `{#each}`. The body before `{:else}` is empty. This is not content passed to the slot: it is the fallback |
| Arguments | `{@render row(it)}` gives arguments, and `{#snippet row(item)}` takes them. Each render of a slot gives the same number of arguments. An argument is read-only in content. Content can run an `{#each}` over a list in an argument |
| Where a slot can be | Among the children of an element, or as the whole body of a block (`{#if}`, `{:case}`, an `{#each}` item). As the whole body of a block the content must be one element or block. A slot that the component forwards as a root of such content of another component takes one element or block too. A component can render a slot more than one time, also in its `{#each}` |
| Forwarding | `{@render children()}` in the content of another use gives the slot of this component to that component |
| Component uses in content | Content can hold uses of components, with content of their own |
| What a write calls | A hole in content reads what it reads next to the use. A hole that reads a slot argument reads the state of the use and what the props of the use read. In the component, an `{#each}` around a slot render refreshes all its items on each write that reaches it |
| Errors (`SLOT`) | At a use: a `{#snippet}` or content for a slot that the component does not have, a slot given two times, a snippet whose number of parameters is not the number of arguments, and more than one root where the slot is the whole body of a block. In content: a write of a slot argument (also `bind:`), and `select=` or `window=` on an `{#each}` over a slot argument. In the component: a different number of arguments in two renders of one slot, a slot render that is not a call (`{@render name}`), and a slot in a part of an `{#await}` |

The targets: html (web and Blitz), DVUI and macOS. In an editor, the language server gives the type and the source of a slot argument on hover (the component's argument, when it is a path), and goes from the name of a `{#snippet}` at a use to the render of the slot in the component. Examples: `examples/slots_tpl`, `examples/slots_nested_tpl` (forwarding and nested uses), `examples/slots_args_tpl` (arguments). Design and rules: [docs/TEMPLATES_DESIGN.md](docs/TEMPLATES_DESIGN.md) 4.6.

### Plugins

A plugin lets an app use a source format that boink does not read itself (markdown, a data file), or make a module that has no file (a route table). The plugin gives boink template text, and boink compiles it as a `.boink` file. Errors in that text, and roc's errors in its holes, are told at the plugin's source file and line.

An app declares its plugins in `Build.roc`, next to `app.roc`. It is a small Roc app on the boink plugin platform, so roc checks the options of each plugin:

```roc
app [plugins] {
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
	upper: "plugins/upper/main.roc",
}

import plugin.BoinkPlugin exposing [Use]
import upper.Upper

plugins : List(Use)
plugins = [
	BoinkPlugin.use(Upper.plugin, { prefix: "made by upper", strict: Bool.True }),
	Exe({ name: "banner", path: "tools/banner", sha256: "...", options: [Str("banner", "hello")] }),
]
```

`Build.roc` can also name the plugin platform and the `BoinkPlugin` package by their release URLs, `roc-boink-plugin` and `roc-boink-plugin-api` in the release's `urls.txt` (Linux x64). A plugin package then names the same `roc-boink-plugin-api` URL. The plugin platform's target is x64musl: its host has no C library, so roc links the plugin runner as one static executable that runs on any x86_64 Linux.

| Kind | What it is | What it can do |
|---|---|---|
| Roc plugin (`BoinkPlugin.use`) | A Roc package that exports a `Plugin(opts, st)` record: `configure`, and the optional hooks `transform`, `load` and `update` | Only compute. Its hooks are pure, so it cannot read files, use the network or start processes. boink gives it the bytes it needs |
| Exe plugin (`Exe`) | Any program of the project that reads and writes one JSON object per line | What the user can do. boink runs it only when its file has the pinned `sha256`, in `.boink/<app>/`, with only `PATH` and `BOINK_*` in its environment. An Exe plugin has the trust of a build dependency |

| Command | Effect |
|---|---|
| `boink build app.roc` (also `check`, `test`, `run`, `dev`) | Builds the plugin runner from `Build.roc` when it changed, then runs the plugins before the templates. Outputs are cached under `.boink/<app>/plugins/` |
| `boink plugin pin app.roc` | Writes the `sha256` of each Exe plugin's file into `Build.roc` |
| `boink build --no-plugins app.roc` | Runs no plugin; a file that a plugin claims is an error |
| `boink build --verify-plugins app.roc` | Runs each plugin two times and fails when the outputs differ |
| `boink explain --app=app.roc Post.md` (also `emit`) | The explain report (or the module) of a file that a plugin claims, each row at its line in `Post.md` |

In `boink dev`, a prose edit in a file that a plugin claims is a markup swap with no build, as for a `.boink` file. So is a markup change of a virtual module, when a file that its `load` named in `deps` changes. A change of `Build.roc` or of a plugin's code makes a new runner. In the editor, `boink lsp` gives the diagnostics of a file that a plugin claims as you type: the plugin's errors and boink's errors, at the line and column of that file, from the buffer and not from the saved file. On save, it also gives roc's errors in the file's holes. Hover and go to definition work in a hole of that file, at its lines: hover gives the type of a name, and definition goes to its place in the script. When the plugin runner is not built yet, the file shows one note while the runner builds in the background; typing does not wait for it. Example: `examples/plugin_tpl` (the Roc plugin `Upper` for `.up` files). How to write a plugin: [docs/RECIPES.md](docs/RECIPES.md) "Plugins". Rules: [docs/TEMPLATES_DESIGN.md](docs/TEMPLATES_DESIGN.md) 5.9a.

#### The markdown plugin

The markdown plugin (`plugins/markdown`, a Roc plugin) makes each `.md` file of an app a template. Add it to `Build.roc`:

```roc
md: "../../plugins/markdown/main.roc",
```

```roc
plugins = [BoinkPlugin.use(Markdown.plugin, { holes: Bool.True })]
```

| Item | Rule |
|---|---|
| Markdown | CommonMark 0.31.2, and the GFM pipe tables (alignment, `\|` for a pipe in a cell). All the blocks go in one `<article>` |
| Holes (`holes: Bool.True`) | `{expr}` in prose, in a link and in a tag is a boink hole. A line that starts with `{#`, `{:`, `{/` or `{@` is a block line (`{#if}`, `{#each}`). `\{` is a brace in the text |
| HTML and scripts | Inline and block HTML go into the template. `<script lang="roc">` and `<script module lang="roc">` go into the template as they are |
| A page with no instance script | A component with `Binds : {}`. A parent uses it as `<Intro />` |
| Front matter | A YAML subset between two `---` lines at the start of the file. It becomes the record `meta` of the module (`Intro.meta.title`); the table is in `plugins/markdown/Front.roc` |
| Heading ids | The slug of the heading's text (lower case, `-` for a space, no other punctuation); a slug used before gets `-1`, `-2`. `# Title {#name}` sets the id |
| Code blocks | `<pre><code class="language-roc">`, with no highlight |
| Errors | The plugin's errors (FRONT MATTER, UNCLOSED HOLE), boink's errors and roc's errors in a hole or in a front matter field are told at the line and column of the `.md` file |

The front matter subset:

| Form | Type of the field |
|---|---|
| `title: Guide`, `title: "Guide"`, `title: 'Guide'` | `Str` |
| `draft: true`, `draft: false` | `Bool` |
| `order: 12`, `order: -3` | `I64` |
| `weight: 1.5` | `Dec` |
| `tags: [a, "b c"]`, or `tags:` and then one `- a` line for each item | `List(Str)` |

A key is a lower-case Roc name. Blank lines and `#` comments are allowed. Any other form (a nested map, `null`, a block scalar, an anchor) is the error FRONT MATTER at its line. Example: `examples/docs_md`. Recipe: [docs/RECIPES.md](docs/RECIPES.md) "Markdown pages".

## Precompiled hole tracking

Precompiled hole tracking is the reactivity model of Boink. It replaces signals. A hole is a dynamic part of a template.

Definition: a handler's write is known by the places it can touch (its lens scope, and the labels that the boink template compiler derives), and only the holes that can read those places are called again; there are no signal objects.

Precompiled hole tracking gets its knowledge in three stages ([hostlib/engine/README.md](hostlib/engine/README.md#three-stages) has the detail):

| Stage | When | What it makes |
|---|---|---|
| 1. Build | The `boink` compiler and the Roc type checker run | Read and write sets of model paths (labels), and lens scopes from the types |
| 2. Template load | One time, when a template loads | One bit for each read path, and a mask of read bits for each write set |
| 3. Run time | Each event | The mask of the handler, then one top-down pass that skips each hole whose bits do not match |

Svelte 3 and 4 also use dirty bits, but they set them when an assignment runs (`$$invalidate`). Boink knows the mask before the handler runs, from its write set.

Signals track reads at run time. Precompiled hole tracking tracks writes by place, mostly at compile time. A place is a dotted path of field names, such as `todos` or `settings.theme` ([docs/BOINK_WRITES.md](docs/BOINK_WRITES.md) 3.1, "Labels are names of places").

| Part | How | Source |
|---|---|---|
| State | One model value. A handler is `s -> s`, lifted by a lens, and writes in place | [docs/BOINK_SIGNALS.md](docs/BOINK_SIGNALS.md) 2 |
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
| `computed`: a derived value that the engine caches and compares | engine built (K1, `5eec6e2`: the derive op, [examples/derived.roc](examples/derived.roc)). The constructors `View.computed` and `Html.computed` are step K2, not built ([docs/BOINK_CONSOLIDATE.md:224](docs/BOINK_CONSOLIDATE.md)) |
| No `effect` outside the view. An effect is a keyed task node in the view (`View.effect`, `Html.effect`). Dirty state belongs to mounted template blocks | by design. In a template, `<boink:effect>` and a handler give a task its writers with `ctx.at(...)`, one write set for each place (step X2, [docs/TEMPLATES_DESIGN.md](docs/TEMPLATES_DESIGN.md) 4.8) |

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
| Branches inside a handler | The write set is the union of the branches. Write reports at run time can narrow it (planned, [docs/BOINK_RUN_WRITES.md:11](docs/BOINK_RUN_WRITES.md)) |
| Precision | An upper bound plus an equality check. Signals give exact precision at run time |

Details, the update rule and the flow of one write: [hostlib/engine/README.md](hostlib/engine/README.md).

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

Estimates for macOS (AppKit), from [docs/TEMPLATE_TARGETS.md](docs/TEMPLATE_TARGETS.md) 1.4: Swift applier 400 to 700 lines, Zig adapter 300 to 600, ABI glue 500 to 1,000, effects 1,000 to 3,000. Limits: the engine works on a node tree with string attributes, so a canvas or game target with no tree does not fit; Roc runs on the main thread only. Steps and the `H` interface: [hostlib/engine/README.md](hostlib/engine/README.md).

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

The full results, the conditions and the steps to record a run: [perf/jfb/README.md](perf/jfb/README.md).

## Install boink with Talon

On Linux (x64, arm64), macOS on Apple silicon and Windows (x64), install boink with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.2
```

Always write `/boink` after the repository name. The bare repository name installs the tool as `roc-boink`. Talon takes the boink app bundle of the release, builds it with `roc build --opt` on the platform `roc-boink-tool`, and installs the executable as `boink`.

On an Intel Mac, the platform has the x64mac target, and the boink that roc builds from it works. `tln tool install` is not tested there yet.

## Start a new app

After the install, make an app:

```sh
boink new my-app                     # a web app; then: cd my-app && boink dev app.roc
boink new my-app --platform blitz    # then: cd my-app && boink dev app.roc
```

`boink dev` (build, watch, a markup change with no build, the model kept over a build) runs on the web, Blitz, macOS and DVUI platforms, from the release bundles with only `roc` and `boink`. On macOS the window keeps its place over a build.

| Flag | Meaning |
|---|---|
| `--platform=NAME` | The platform of the app: `web` (the default), `blitz`, `dvui` or `macos`. The names are the directories of `templates/new/`. |
| `--urls=FILE` | Take the bundle URLs from FILE, a `urls.txt` or a `manifest-macos.json`, and do not download them. |

The directory must be empty or must not exist. boink writes `app.roc` and `Counter.boink` (a counter) from the template of the platform, and prints the next step. The header of `app.roc` names the bundles of the release of this boink: boink downloads `urls.txt` of its own version from the GitHub release (`manifest-macos.json` for `macos`) with `curl`, which follows redirects. The download has a time limit of 60 s. Without `curl`, use `--urls`. A dev build of boink has no release, so it needs `--urls`. The environment variable `BOINK_RELEASE_BASE` replaces the base URL `https://github.com/Karakatiza666/roc-boink/releases/download/`. It is a test hook: the release check uses it to point boink at a local server. boink uses only HTTPS, also after a redirect; plain HTTP is allowed only for a base on `http://127.0.0.1`. A downloaded list must be the one of this release: every URL must start with the download URL of this version.

## Release

A user of a release takes two things: the URL of the platform bundle, which an app names in its header and Roc downloads, and the `boink` archive of their system. There is no SDK archive and no platform to copy into a project. The examples are in the repository (`examples/`, for Blitz `examples/blitz` and `examples/widgets`, for DVUI `examples/dvui`); guides: [docs/dvui/README.md](docs/dvui/README.md), [docs/gpu/blitz-design.md](docs/gpu/blitz-design.md).

`tools/zig/zig build release` builds the hosts and `boink`, then `scripts/release.sh` writes to `dist/<version>/`:

| File | Content |
|---|---|
| `roc-boink-core-<hash>.tar.zst` | The core package |
| `roc-boink-html-<hash>.tar.zst` | The HTML package |
| `roc-boink-html-widgets-<hash>.tar.zst` | The components package (`packages/ui` with `ui.css`, alias `ui`) |
| `roc-boink-web-<hash>.tar.zst` | The web platform, one bundle for every app (hand-written or with templates) and every stage. Its root is the platform with the release host, so `roc build` makes the production build. `check/` is the platform with the check host and the render law check, and `dev/` the platform of `boink dev` with the files of its server (`www/dev.mjs`, `www/dev-client.js`, `www/runtime.js`, `www/index.html`); `boink check`, `boink build --check` and `boink dev` build on them |
| `roc-boink-runtime.js` | The browser runtime, without its comments: the file a page hosts, for a release build and a check build alike. The same file is `www/runtime.js` of `roc-boink-web`; `dev/www/` keeps the commented source |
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

The DVUI platform is one URL too, `roc-boink-dvui-platform-<hash>.tar.zst` (`scripts/release-dvui.sh <version>`, after `scripts/release-dvui.sh build`), with its vocabulary package `roc-boink-dvui`, and `header-dvui.roc` names both. The bundle's root is the window platform, so `roc build app.roc` makes the window app. `headless/` is the headless platform as a whole directory (no window, no SDL): `boink build --headless app.roc` builds a command-line tool on it (boink passes `--replace-dep <the platform URL> <roc cache>/<hash>/headless/main.roc` to roc; guide: [docs/dvui/README.md](docs/dvui/README.md#release)). `scripts/release-dvui.sh check dist/<version>` builds and runs apps on both from an empty Roc cache.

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

An app with templates uses the same header, gives the op list of its template as `ops` in its `main`, and builds with `boink build` (`tools/zig/zig build boink` makes `zig-out/bin/boink`), which takes the same options as `roc build`. boink compiles the templates into a copy of the app in `.boink/` and writes nothing next to your sources: add `.boink/` to `.gitignore`.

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

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Page.ops
```

```sh
boink build --opt=size --specialize=yes --target=wasm32 --wasm-stack-size=1048576 --output=www/app.wasm app.roc
```

`www/index.html` imports `roc-boink-runtime.js` and calls `mount({ wasm: './app.wasm', root, flags: '', check })`, as `platforms/web/www/index.html` does. Set `check: true` only with a check build (`boink build --check`). Storage (`storage_get!` and the rest) keeps its keys under the mount option `storagePrefix`; the default is the path of the wasm URL and `:` (`/todos/app.wasm:` for `./app.wasm` on `/todos/`), so two apps on one origin keep apart and the app does not see the dev server's `boink-dev-keep`. Pass `storagePrefix` when the app's wasm URL changes between releases, or to share keys between apps.

## Run an app

```sh
tools/zig/zig build web-apps
node platforms/web/www/serve.mjs 8788 speed    # from the repo root
```

Then open <http://localhost:8788/counter/> or any other example by name.

## Add an app

1. Create `examples/<name>.roc`, or `examples/<name>/app.roc` with optional modules next to it. Copy the header from `examples/counter.roc` (one more `../` in a directory).
2. Optional: `examples/<name>/www/index.html` (else the dev server uses `platforms/web/www/index.html`), and a browser test `tests/e2e/<name>_test.roc` or `examples/<name>/tests/*_test.roc`.

`zig build` finds new apps without a change to `build.zig`.
