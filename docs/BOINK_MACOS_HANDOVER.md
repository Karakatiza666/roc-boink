# Boink on macOS: handover brief for the Mac developer's agent

Status: 2026-11-28, as built on branch `macos-ci` (head `7445fad`, base master `37eb364`). The brief of 2026-11-24 was worked by the Linux sessions with GitHub macOS runners, not by a developer on a Mac: section 1.3 is the state of the tree, 1.3a the way to work (the runner workflow and the Linux test target), 1.3b what is left, 1.8 what the host does for each shared feature. Sections 2 to 6 are the original brief for a Mac developer's agent; they are kept where they still hold, and the parts that the decisions below removed are marked. Scope (user, 2026-11-28): macOS is used only through `.boink` templates with the macOS schema (`packages/macos/boink.zon`); L3 for macOS (hand-written `Mac.roc` builders with `View.node`) is out of scope, so criterion S2, the L3 size records and step 7 of 5.3 are gone. `examples/macos/counter_l3` (L3) stays in the tree as a compile check only. If a row of 1.3 has no state, ask the repository owner.

Reader: a coding agent (Claude Code or similar) on an Apple silicon Mac, working for a developer who did not take part in the Linux work. This file stands alone. Read it all before you plan.

Evidence labels: [source: file:lines] read in the named code or doc; [measured] counted or run; [inferred] reasoning, not checked.

## 1. Purpose and context

### 1.1 What boink is

| Item | Fact |
|---|---|
| Name | Boink: the Shpadoinkle architecture in Roc. "Shpadoinkle" names only the architecture; every package, tool and symbol is `boink` [source: README.md:3, :9] |
| Model | A view is a pure function of one model; a handler is a continuation (`Model -> Model`); no `Msg`, no `update` [source: README.md:9] |
| Layers | 1: platform (block runtime, host); 2: core (`packages/core`: `View`, `Lift`, `Lens`, `Ctx`, `Await`, `Io`, `Writer`, `Template`); 3: frontend vocabulary (`packages/html` for the web, `packages/macos` here) [source: README.md:13-19] |
| Engine | One shared engine in Zig (`hostlib/engine`): op list, blocks, keyed reconcile (LIS), subscriptions, tasks, leaving blocks, derived values (op 16), await blocks (op 17). Its update method is "precompiled hole tracking": write sets against the read sets of the holes, as H1 set ids (`u32`), narrowed at run time by arm reports (V). A host is a comptime parameter `H`; the output is `.html` or `.tree` [source: hostlib/engine/engine.zig:14-61; hostlib/engine/compile.zig:1-30, :51-82] |
| Templates | `.boink` files (Svelte-like, with Roc expressions), compiled by `boink` (Zig, `zig/boink/`, version 0.0.1) into Roc modules. `boink build app.roc` compiles the templates, runs `roc build` and maps errors back to `.boink` lines (`docs/TEMPLATES_DESIGN.md` 5.9, 6) |
| L3 | The same apps written by hand in Roc with the builders of a vocabulary package and `Lift`/`View`, with no `boink`. Out of scope for macOS (see the status) |
| Hosts today | web (wasm), desktop (Blitz, Linux), DVUI (a full target since D8, `docs/TEMPLATE_TARGETS.md`; parity plan in `docs/DVUI_PARITY_DESIGN.md`). macOS is new |

### 1.2 What the Linux session built for macOS

The design is `docs/TEMPLATE_TARGETS.md`: a schema per target (D5: a `.zon` file per vocabulary package), the target from the platform line of `app.roc` (D6), the `ops` export for macOS (D7), and the macOS stack of its section 3.5:

```
app.roc + *.boink --boink (macOS schema)--> Roc modules (packages/macos encoders)
        |
        v
Roc app --- ops / holes / handlers ---> Zig engine adapter (platforms/macos/engine, .tree output)
                                             | op buffer: TEMPLATE CLONE TEXT ATTR PROP BOOL ON MOVE REMOVE SUB UNSUB
                                             v
                               Swift backend (platforms/macos/host): Applier.swift over the
                               upstream AppKit views  <--- AppKit events ---> boink_engine_dispatch / fire
```

The AppKit views come from roc-native-macos (https://github.com/lukewilliamboswell/roc-native-macos, UPL 1.0). Its engine (roc-signals) is not used: the shared boink core and engine replace it.

| Step (TEMPLATE_TARGETS 5.2) | Content | Runs on Linux? |
|---|---|---|
| T4, T4w | recording-host probes: op stream of counter and todos; table form of a lazy list | yes |
| T10 | import of the upstream Swift views, encoders, licence files, `platforms/macos/UPSTREAM.md` | copy only |
| T11 | `packages/macos`: `Mac.roc` (builders, typed props, encoders) and `boink.zon` | `roc test`, `roc check` |
| T12 | `platforms/macos/main.roc` and `Host.roc` (Roc platform, `ops` path, targets `arm64mac` and, since M0, `x64glibc`); `examples/macos/counter`, `todos` (and `counter`, L3, a compile check) | `boink check`, `roc check`, `roc test`; no host, no link |
| T13 | Zig engine adapter `platforms/macos/engine/`, `zig build macos-engine` | replay test; cross-build of `libboink_engine.a` |
| T14 | Swift backend: `Applier.swift`, event routing, C header, timers; `scripts/macos.sh` | no AppKit on Linux: built and checked on the runner |
| T15 | acceptance on Linux: TEMPLATE_TARGETS 5.3 | yes |
| T16 | this brief and `platforms/macos/README.md` | yes |

`{#await}` (docs/TEMPLATES_DESIGN.md 4.3) works on macOS since step M10 (AW6 step 6.5b, 2026-11-28): `.awaits = true` in `packages/macos/boink.zon`; `platforms/macos/main.roc` passes `ops` a settle that lowers the part (`Template.settled_await_checked`, the desktop ops flavor) and hands its table to `Host.settle!` (`roc_settle`); the engine adapter's `startAwait` hook makes the pending part's block the owner of the await's task (a freed block cancels it, R6), and `tasks.zig` `settle` swaps the part in on the main stack (`Engine.settle`). The static render is in law mode, with `lawPage`. Tests: goldens `tests/boink/target_macos_await` and `target_macos_await_each` (roc check, roc test), `examples/macos/search` with `tests/macos/search.steps` and `specs/search.scm`. Before M10 an `{#await}` was the error `AWAIT TARGET` (AW6.5a).

### 1.3 State at handoff

The states below are those of `macos-ci` at `7445fad` (2026-11-28), read from the tree and `git log macos-ci`. Step names M0 to M20 are the plan rows of `.tmp/design/macos-parity.md` (the plan is not in the repository; the commit messages repeat each step). A merge commit is named where the step was built on its own branch. Trust this table over the plan.

| Part | Path | State | Commit | Note |
|---|---|---|---|---|
| Schema support in boink (T5 to T7) | `zig/boink/src/` | done | `eb61650`, `72bd06c`, `55cd2f4` | |
| T4 and T4w op-count probes (C1, C5 evidence) | `experiments/boink-targets/macos-ops` (removed) | retired | `a973ffd` | removed (MC3 of `docs/BOINK_CONSOLIDATE.md`); the adapter tests in `platforms/macos/engine` replace it |
| Upstream import | `platforms/macos/UPSTREAM.md` | done, kept up to date | `85b8dbe`; rows added with each step | upstream `1b4142f` is still `main`; CI step `macos-upstream` |
| Vocabulary and schema | `packages/macos/Mac.roc`, `MacAnim.roc`, `boink.zon` | done | `e4c7295` (T11); `87a6716` (M14, M15 `.engine`, the directives `transition`, `in`, `out`, `animate`); `ddf8466` (M6 `pin`); `273f05b` (M10 `awaits = true`); `f75afa6` (M19 `surface`, `overlay`, the `shader` event); `83129d6` (M20a `media`) | 24 elements; the events `click`, `input`, `change`, `submit`, `select`, `hover`, `key`, `shader` |
| Roc platform | `platforms/macos/main.roc`, `Host.roc`, `Worker.roc` | done | `b582e68` (T12); `809dd73` (M9 tasks); `b1dd20a` (M12 HTTP, kind 1 of `Host.call!`); `bb4e626` (M18 `Worker.roc`, kind 40) | targets `arm64mac` and `x64glibc` (M0) |
| Zig engine adapter | `platforms/macos/engine/` | done | `f87a085`, `7180aaf` (T13); `87a6716` (M14 animation records, `boink_engine_left`); `809dd73` (`tasks.zig`); `273f05b` (`startAwait`, `settle`); `bb4e626` (`workers.zig`) | the engine is `hostlib/engine`, unchanged |
| Linux test target (O1) | `engine/linux_host.zig`, `scene_eval.zig`, `anim_eval.zig`, `tests/macos/` | done | `d8d8c40` (M0; merge `4c41ea8`) | the recording sink; `zig build macos-linux-test`, `macos-linux-spec` |
| Swift host | `platforms/macos/host/` | done except files and Metal (1.3b) | `6b509a2` (M1 skeleton), `f8a755d` (M2 `Applier.swift`, `App.swift`), `a8cef46` (M4), `ddf8466` (M6), `2049d0a` (M7 `Shortcuts.swift`), `59ec2dc` (M16 `Anim.swift`), `b1dd20a` (`Http.swift`), `bb4e626` (`Workers.swift`), `f75afa6` (`Drawing.swift`), `83129d6` (appearance) | the five taken view files plus those; a test build has the step mode and the spec mode (`host/test/`) |
| Build script | `scripts/macos.sh` | done | `6b509a2`; commands added per step | `versions`, `typecheck`, `host [test]`, `sysroot`, `build`, `nm`, `app`, `spec`, `live`, `timing`, `bundle`, `bundle-check` |
| Examples (all `.boink`) | `examples/macos/` | 17 apps, below | | `counter`, `todos` (M2, M4), `contacts`, `bulk` (M6), `ticker` (M3), `gallery` (M7), `about` (M8), `tasks` (M9), `search` (M10), `http_fetch` (M12), `fade` (M16), `bench_rows`, `bench_grid` (M17), `visualizer` (M19), `appearance` (M20a), `workers`, `worker_limits` (M18) |
| Spec runner (T17s) | `packages/spec`, `engine/linux_host.zig`, `host/test/Spec.swift` | done | `e59c2d0` (M3) | 31 specs in 15 apps; `docs/BOINK_SPECS.md` 6.3 |
| Tasks and `{#await}` | `engine/tasks.zig`, `adapter.zig` | done | `809dd73` (M9), `273f05b` (M10) | the DVUI scheduler (`sched.zig`, `fiber.zig`, `guard.zig`) runs under the adapter, with an aarch64-macos branch; T4f probe `c5165fb` (M5) |
| HTTP | `host/Http.swift`, `tasks.zig` | done | `b1dd20a` (M12); `7445fad` (body copied once) | `Http.send!`, `ctx.get!`; simulated in test builds; one live run on the runner's localhost |
| Workers | `engine/workers.zig`, `Worker.roc`, `host/Workers.swift` | done, deviations W1 to W10 (`UPSTREAM.md`) | `bb4e626` (M18); `de14d79` (thread-safety fixes) | pure Roc jobs on a pool of background threads |
| Animation (T18) | `host/Anim.swift`, `MacAnim.roc`, `adapter.zig` | done | `87a6716` (M14, M15), `59ec2dc`..`4d2daa3` (M16) | Core Animation player; the specs read values at fake times (`expect-anim`) |
| Surface and overlay (M19 a, c) | `host/Drawing.swift`, `SurfaceSource.swift`, `engine/scene_eval.zig` | done, Core Graphics only | `f75afa6` (merge `824ed27`) | Scope, Echo, Bands and Shaders modes of `visualizer`; shaders report `fallback` (D12) |
| Appearance (M20a) | `host/Host.swift` (`reportMedia`), `boink.zon` `.subs` | done | `83129d6`, `b4600cf` | `<boink:media feature="prefers-color-scheme">`; `BOINK_APPEARANCE=dark` in test builds |
| Benchmark (M17) | `bench_*`, `tests/macos/bench.md` | counts checked, times recorded | `3460f74` (merge `c61aacd`); perf `a88ba3c`..`e409012` (merge `2eb67ff`) | the pass rule of 3.3 is judged on a Mac, not on the runner (3.3) |
| Bundle (M8) | `scripts/macos.sh bundle` | done | `f8628eb` | `.app` with `Info.plist`, icon and `assets/`, file-checked |
| Guide | `platforms/macos/README.md` | done | M20b | |
| Storage and files (M11, M13) | `host/Files.swift`, `hostlib/store.zig` | built after the date of this brief | `b47dd140a` (2026-11-30) | `core.Stored` in UserDefaults, open and save panels, drop zones (`examples/macos/stopwatch`, `file_inspector`). The other parts of this brief that call storage or files not built are older than this row |
| Audio, ports, Metal (D8, D9, D12) | none | not started | | 1.3b |

### 1.3a How to work: the Linux test target and the runner workflow

Most of the work needs no Mac. Three layers, from cheap to dear:

| Layer | Where | What it checks | Command |
|---|---|---|---|
| Roc and boink | Linux | `roc test packages/macos`, the goldens `tests/boink/target_macos*` (`zig build boink-test`), `boink check` of every template example of `examples/macos` | `tools/zig/zig build boink-test` |
| Engine adapter | Linux | the replay tests with a fake Roc, the symbol check of the aarch64-macos library | `tools/zig/zig build macos-engine-test` |
| Linux test target (O1, M0) | Linux | a real `.boink` app on the real adapter, tasks, workers, animation values and scenes included, with a recording sink in place of Swift; steps (`tests/macos/*.steps`) and specs (`examples/macos/*/specs`) with golden transcripts and verdicts | `tools/zig/zig build macos-linux-test` and `macos-linux-spec` |
| Swift host | GitHub `macos-15` runner | the Swift compiles and links, and the same steps and specs pass on the real AppKit applier | `scripts/macos.sh` jobs below |

Rule: a spec is written and passes on the Linux test host first; the runner then only checks the Swift layer (its verdict lines must equal the Linux golden). The runner is for good fits: builds, counts, tree dumps, scripted runs with simulated effects, animation values at fake times, screenshots as artifacts. It is not for accessibility, Finder drops, file panels, TCC prompts, audio devices, interactive debugging or wall-clock timing.

The workflow `.github/workflows/macos.yml` runs on a push to `macos-ci`, `macos-ci-*` or `ios-ci-*` (one branch per step; `macos-ci/x` cannot exist next to `macos-ci`), or by hand, never on master, tags or pull requests. It is skipped for a docs-only push (`docs/**`, `**.md`) and for a commit message with `[skip mac]`. GitHub has few macOS runners, so the workflow has one macOS job, `mac`: it runs every selected section one after the other on one runner (the order is in the comment at the top of the workflow). `ci/macos-jobs` (one name per line, in the same push) selects the sections, and the iOS sections too (the header of that file lists them):

| Section | Line in `ci/macos-jobs` | Content |
|---|---|---|
| `engine` | `engine` | `zig build macos-engine` and `macos-engine-test`, native aarch64-macos |
| `check` | `check` | `boink check` of each template `examples/macos/*/app.roc` |
| `typecheck` | `typecheck` | `swiftc -typecheck` of the host and of its test build: the cheap loop for Swift errors, about 1 minute |
| `probe` | `probe` | the T4f fiber probe under a running `NSApplication` (M5) |
| `stubprobe` | `stubprobe` | MSP1: `counter` and `swap` linked with only generated `.tbd` stubs and roc's libSystem under `env -i` (no SDK), their specs run, the stubs checked by the overlay check; the logs, not the stubs, are the artifact |
| `host` | `host` | `libhost.a` (cached on the hash of its inputs), the overlay check of its Swift symbols against the stubs, `counter` linked, the symbol check |
| `apps` | `app NAME` | the test host, the app built and run on `tests/macos/NAME.steps`, the transcript diffed with `NAME.out` |
| `apps` (checks) | `edit`, `edit-mutant`, `menus`, `ax`, `ax-mutant`, `window`, `tab`, `tab-mutant`, `keys`, `shot` and the host mutants `pin-mutant`, `fade-in-mutant`, `reduce-motion-mutant`, `swap-reduce-mutant`, `swap-edge-mutant`, `disclose-layout-mutant`, `spring-mutant` (each `WORD APP`) | the Edit menu, the standard menu bar against `tests/macos/menus-APP.out`, the accessibility tree against `tests/macos/ax/APP.ax`, resize and close, the Tab order, undo and the key view loop, screenshots; a mutant is a test host with one behaviour removed, and the check must fail on it. `shot`, `window` (partly) and `keys` are reports |
| `specs` | `spec APP NAME` | the app built, `APP/specs/NAME.scm` run in the spec mode, the verdict diffed with `NAME.verdict` |
| `specs` (its bundles step) | `bundle APP` | `NAME.app` made and file-checked, its specs run on the bundle's executable |
| `lives` | `live APP` | real HTTP to a `python3 -m http.server` on 127.0.0.1 (never the internet) |
| `timings` | `timings` | timed launches of the bench apps, and their specs three times, on the release and the test host |
| `releases` | `release APP`, `shot APP` | the release host (no test hooks), the app bundled and opened with `BOINK_TIMING=1`; the Stopwatch's UserDefaults across two launches, App Transport Security, the quarantine flag; window screenshots |
| `outside` | `outside` | an outside user's build: only what a user would get, copied outside the checkout and built with the Command Line Tools selected (stubs and sysroot copied from the CLT SDK) and with no Apple tools |
| `safari` | `safari` | the hydrate and await examples in real Safari through SafariDriver |
| `release-bundle` | `release-bundle` | the platform bundle `roc-boink-macos` (`scripts/release-macos.sh`): the test code check, the release host, `host-check`, `bundle` (generated stubs, overlay and layout checks, `roc bundle`, `manifest-macos.json`), then `check`: `counter` and `todos` built from the bundle URLs with no SDK; the iOS half and `dvui-arm64mac/`. The first section of the job |
| `release-bundle` (upload) | `release-bundle-upload` | the bundles, `manifest-macos.json`, `stubs.txt` and `dvui-arm64mac/` as the artifact `release-macos`, and the iOS bundles as `release-ios`, 7 days |
| `axprobe` | `axprobe` | the accessibility trees of release apps read by another process, with Calculator as the control (a report) |
| `keysprobe` | `keysprobe` | undo, redo and Tab as real keys from outside on release bundles, with TextEdit as the control (undo and redo gate) |
| `boink-test` | `boink-test` | `boink test --host=macos` on a new macOS project, on the Swift test host |
| the job | `os IMAGE` | the runner image of the one job, in place of `macos-15` (at most one line). The input `os` of a run by hand wins over it |

Xcode: the sections use Xcode 26.3 (the workflow's `XCODE`), except `release-bundle`, `macrepro`, `outside` and the DVUI sections, which run first and use Xcode 16.4. The stubs of the platform bundle come from the SDK of the Xcode that built the host, and apps must run on macOS 15, so the host may not need a Swift runtime newer than macOS 15's (Swift 6.2 and newer call `swift_coroFrameAlloc`). The `release-bundle` section checks it (`host-check`).

Budget practice: one push per real attempt, with only the sections the step needs in `ci/macos-jobs` (the full list goes back in a `[skip mac]` commit before a merge); the time of a run is the sum of its sections, and the job ends at 6 hours; a cheap check first (`typecheck` before `host` or `apps`); read a failure with `gh run view ID --log-failed` and fetch artifacts with `gh run download`. Everything on the repository is public, so a runner log may not hold a secret or a private path. Locally, run every build in a capped scope (`systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0 timeout 600`), one heavy job at a time.

### 1.3b What is left

| Item | State and plan |
|---|---|
| M11 stopwatch and storage (D2, D4) | `examples/macos/stopwatch` (`<boink:every>` under `{#if running}`, laps kept in storage; user decision Q6: `reload.scm` checks a kept lap). Needs the core storage effect |
| M13 files (D5, V20, V21, E5) | `file-button` and `drop-zone` elements with a `files` event, `file_inspector`, `Files.swift` parts (handle table, read, SHA-256, URL, save panel). Needs the core file effects. The workers' deviation W3 (no file jobs, no preparations) closes with it |
| Core storage and files (O3) | one generic reply effect `Ctx.Effect` case `Call(U32, U64, Str, List(U8))`, the Reply twin of `Io.call!`; storage kinds 70 to 73, file kinds 80 to 84; step C0 first (move `Digest`, `DigestFile`, `Url` onto it, with sizes before and after). Approved by the core owner and the user: the web handling goes in `runtime.js` (a budget raise is the user's call), `storage` gets its own field in `Allow` unless that costs bytes in apps that never call `restrict`, 64 live handles, a test-only decoder, spec steps on SP3b's `Step` and `Emit` shape. Core and spec hunks go to the core owner before they land. Design: `.tmp/design/core-storage-files.md`; shared change, so rule 4.2 applies (goldens, `zig build test`, `sizes`) |
| Starter and player (M19 b, d) | audio (D9), ports (D8: `<boink:port>` and an audio session as a port service), `file_button`, storage, lyrics. The visualizer's Gallery mode waits for audio and files too |
| Metal (D12) | `SurfaceMetal.swift`, `SurfaceShaders.swift`, `AVTiming.swift` are not taken: a surface with shader sources reports `fallback` |
| Cleanup queue, open items | Lazy each: no animation on scroll (user decision 2026-11-28): the engine must emit no animation record for rows a lazy each mounts or unmounts by scrolling (a shared-engine change, cleared with the engine owner, not built). The Linux `zig build macos-engine-test` nm-check step failed locally in an earlier run (log `.tmp/mac-eng.log`, 2026-11-28) while the CI `engine` job was green. At 88d574b it passes (23 of 23 tests) in a fresh worktree on three paths: `zig build macos-engine-test` with the warm cache, the same with a cold `--cache-dir`, and `scripts/ci.sh --only macos-engine`. Cause not found, not reproducible now; the old log lists 15 undefined symbols of a library older than M9, M13 and M18, so a stale library or an outdated `LIBSYSTEM` list is the likely cause. Proposals for the owners: check only the blocks a select write could change in the convention check (spec runs only), a node mirror as an array by handle with attributes by index (`tests/macos/bench.md`). Unsettled: `store_struct` and `store_tag` add no visibility edge in the Roc compiler's `arc_solve.zig`, so a value stored into a struct that later crosses to a worker might keep a non-atomic count |

### 1.3c Design 0010: the macOS gaps (2026-12-31)

Built on branch `mac-gaps`. The Linux test host and the specs check these parts. No Linux check compiles Swift, so only the macOS runner checks the Swift layer. The rows of 1.3 and 1.3b are older than this section.

| Part | State | Docs |
|---|---|---|
| Controls: text fields, `switch`, `radio`, `stepper`, pickers, `tabs`, groups, `link`, `meter`, looks, fonts, layouts, `asset-image src` | built | `site/content/macos/templates.md` |
| Lists: tables, selection, drag reorder, `outline`, `tiles`, paged lazy lists | built | `site/content/macos/lazy-lists.md` |
| Shell: windows, close and quit guard, menus, toolbar, dialogs, sheets, popover, panes, status items, Dock tile, hidden windows | built | `windows.md`, `menus.md`, `toolbar.md`, `dialogs.md`, `panes.md`, `menu-bar-apps.md` in `site/content/macos/` |
| Services: clipboard, files and folders, paste, open, drag out, notifications, print, region, announce, accessibility settings, media | built | `site/content/boink/` |
| `core.Process`, `core.Sqlite`, `core.Tcp`, grants | built | `site/content/boink/system.md`, `sqlite.md`, `tcp.md`, `grants.md` |
| `core.Worker` streams, file folds, heap for each job, finish on quit | built | `site/content/macos/workers.md` |
| Bundle: `MacBundle`, sandbox, hardened runtime entitlements, notarize | built. CI cannot check real notarization | `site/content/macos/bundle.md` |
| Surface shaders (Metal) | not built, by decision. `gpu-surface` covers custom pixel work | `site/content/macos/templates.md` |
| Audio player session (`host/Audio*.swift`), ports | not built | `platforms/macos/UPSTREAM.md` |

### 1.4 What was never run on a real Mac by a person

Every Swift file compiles and runs on the runner (`macos-15`, Xcode 26.3), and the step and spec modes drive the real AppKit applier there. What no check covers:

| Item | Why |
|---|---|
| Interactive use: a real pointer, key focus rings, menus opened by hand, window resizing by hand | the runner has no display or user |
| Accessibility labels and roles | out of the good fits |
| Smoothness of Core Animation and frame pacing | a VM has no reliable display timing |
| Release build timings | the runner's times are noisy (`tests/macos/bench.md`); the pass rule of 3.3 needs a Mac |
| A launch through Finder, signing, notarization | the bundle is ad-hoc signed and file-checked only |
| Metal, audio output | not taken (D12, D9) |

Line counts of the upstream host files [measured, `wc -l`]:

| Upstream file | At `15f3a0e` (design) | At `1b4142f` (T10) | Here |
|---|---|---|---|
| `host/Views.swift` | 1,058 | 1,106 | taken, changed (UPSTREAM.md) |
| `host/Frames.swift` | 275 | 275 | taken, kept |
| `host/Lists.swift` | 329 | 338 | taken, changed (M4) |
| `host/Hover.swift` | 99 | 99 | taken, kept |
| `host/Assets.swift` | 176 | 187 | taken, kept |
| `host/Drawing.swift`, `SurfaceSource.swift` | | | taken at M19 (changed, kept) |
| `host/Keys.swift` | 230 | 230 | dropped (C4) |
| `host/Host.swift`, `App.swift` | 468 | 532 | rewritten with the upstream names (UPSTREAM.md) |

### 1.5 Read these first

| Document | Sections | Why |
|---|---|---|
| `docs/TEMPLATE_TARGETS.md` | 1.4, 1.5 (comparison, C1 to C6), 2 (decisions D1 to D7), 3.5, 3.6, 5.2 (T4f, T13, T14, T17, T18), 5.5 (benchmark) | the design |
| `docs/TEMPLATES_DESIGN.md` | 4 (the language; 4.3 `{#await}`, 4.5 handler statements, 4.8 task writers), 5.9 (line map), 5.10 (ops export), 5.13 (lazy list), 6 (build) | `.boink` and `boink` |
| `docs/BOINK_SCHEMA.md` | 20.1 (`awaits`), 21 (the macOS schema), 22 (`window`) | the schema fields of `packages/macos/boink.zon` |
| `docs/BOINK_WRITES.md` | 3 (labels, write descriptors, edit reports), 7 (steps) | sets and edits, which the macOS engine uses as is |
| `docs/BOINK_RUN_WRITES.md` | 3 (arms and arm reports) | run-time write sets; they reach the engine through `roc_edit` |
| `docs/BOINK_TASK_WRITES.md` | 3 (writers: `io : Io({})`, `Writer(T)`, `ctx.at`), 4.3 (await in engine and core), "User decisions after Y0, Y0b and AW0b" | what tasks and `{#await}` need from a host (T17, AW6) |
| `docs/BOINK_SPECS.md` | 1, 3, 6.2 | the `.scm` spec format and the four runners; the macOS runner is built (6.13, T17s) |
| `docs/ANIMATION_DESIGN.md` | 4 (engine and ops), 5 (host contract) | the animation records and the host contract; T18 is built (M14 to M16) |
| `docs/ANIMATION_ENGINES.md` | 6.4 (macOS fit) | the `MacAnim` engine module and the Core Animation player (built) |
| `platforms/macos/UPSTREAM.md` | all | which upstream file became which file here |
| upstream `docs/architecture.adoc` | views, layout, lists, keys | how the views work |

### 1.6 The Roc platform interface (T12)

`platforms/macos/main.roc` and `platforms/macos/Host.roc` are the authority. The host (the Zig adapter and the Swift host) defines each hosted symbol and may call each provided symbol. `exposes [Worker]` makes `Worker.roc` the platform's own module (M18).

| Kind | Symbol | Roc side | Note |
|---|---|---|---|
| requires | `main : App(Model)` | the app | one value, `main = App.{ init!, view, ops }` (core `App`, FL1). `ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)` is the op list (D7): `Foo.ops` of a `.boink` module, or `\|c, _\| Template.lower_checked(view, c)` in an L3 app (out of scope). `ops` is an optional field: an app without it checks with roc, but `boink check`, `build` and `dev` refuse it before roc runs (NO TEMPLATE at the `main =` line, exit 1; an `ops` written by hand passes), and built with roc alone it crashes in `roc_view` at the start with "This app has no template. ...". The AppKit host prints the text and exits 1; the Linux test host and the Swift host's step mode end the transcript with `fatal: roc crashed: ...` and exit 3 (tests `tests/boink/macos_no_ops`, `tests/macos/no_ops.out`). `keep` and `dev` are not read [source: platforms/macos/main.roc] |
| provides | `roc_init` | `main.init!` with the `Ctx` of block 0 | gives `Box(Model)` |
| provides | `roc_view` | `main.?ops`: `ops(ctx_for, settle)`, or the crash of an app without `ops` | the template ops; the `View` tree is not built. The second argument is the settle of an `{#await}` part: it lowers the part with `Template.settled_await_checked` (the desktop ops flavor) and hands its table to `Host.settle!` (M10) [source: platforms/macos/main.roc] |
| provides | `roc_render` | `View.render(view, model)` | the static markup, for the T13 replay and scripted runs |
| provides | `roc_inspect` | `Str.inspect(model)` | for `expect model` in test scripts |
| provides | `roc_drop_hole`, `roc_drop_diff`, `roc_drop_keys`, `roc_drop_model`, `roc_drop_str` | no work | as on the desktop: their types make the glue emit the layouts of `Template.Call` and `Template.Pair` |
| hosted | `roc_timer` | `Host.timer!(block, key, ms, reply)` | `ctx.after!`, `now!`, `debounce!`; a new timer with the same key replaces the old one |
| hosted | `roc_cancel` | `Host.cancel!(key)` | `ctx.cancel!` |
| hosted | `roc_log` | `Host.log!(text)` | `ctx.log!` |
| hosted | `roc_edit` | `Host.edit!(name, numbers)` | the edit report of the running handler (W5) and its `arm <mask>` report (V2), for the engine (`Ctx.say!` kind 10, main.roc:111). Keep passing kind 10: DVUI drops it and loses the run-time sets |
| hosted | `roc_fail` | `Host.fail!(block, reply)` | the reply effects that no host runs yet (a digest, the URL, a file upload): the host calls the reply after the turn with status 0 |
| hosted | `roc_call` | `Host.call!(kind, num, text, body)` | every core `Io` operation by kind (`docs/gpu/DESIGN.md` 5.3): sleep, yield, the time, log lines, keys, the wait for a write, 1 HTTP (M12), 40 the wait for a worker job (M18); the others answer status 0 until M11 and M13 |
| hosted | `roc_write`, `roc_model`, `roc_env` | `Host.write!`, `model!`, `env!` | a task's write to the model through a block's env, now or at the end of its scope, with the writer tag in `mode >> 8`; the model and the env of a block (M9) |
| hosted | `roc_start`, `roc_cancel_key` | `Host.start!`, `cancel_key!` | start a task owned by a block or by the running task; cancel by key (M9) |
| hosted | `roc_settle` | `Host.settle!(block, table)` | the settled part of an `{#await}`, swapped in for the pending part (M10) |
| hosted | `roc_work`, `roc_work_take` | `Host.work!`, `work_take!` | a pure job for a worker thread, and its answer (M18) |
| target | `arm64mac` | `libhost.a`, the app, `libobjc.tbd`, `libswiftCore.tbd`, `libswiftDispatch.tbd`, `libswiftObjectiveC.tbd`, `AppKit.tbd`, `CoreFoundation.tbd`, `CoreGraphics.tbd`, `CoreText.tbd`, `Foundation.tbd`, `QuartzCore.tbd`, `UserNotifications.tbd`, `Quartz.tbd` | in `platforms/macos/targets/arm64mac/` (git-ignored) and `targets/macos-sysroot`, both made by `scripts/macos.sh host` from the Mac's own SDK (never downloaded, never shipped; O3 answered: the Xcode SDK) |
| target | `x64glibc` | the app alone, an archive | the Linux test target (M0): linked with `linux_host.zig` by `zig build macos-linux-test` |

The rule for Swift symbols: every Swift symbol (`_$s...`) that `libhost.a` leaves undefined (`nm -u`, less what it defines itself) must be exported by a `.tbd` stub of the `arm64mac` link inputs, directly or through a library the stub re-exports (`reexported-libraries`, followed among the stubs' documents, such as the Swift Foundation overlay inlined in `Foundation.tbd`). Only the stubs in the table are linked, so a symbol of a Swift overlay that none of them exports, such as the CoreGraphics overlay's, fails the app's link: `undefined symbol: _$s12CoreGraphics7CGFloatVMn` (the run of 2026-12-09: MAA4's disclosure kept an `[NSRect]`). The usual cause is a CGFloat that crosses into a generic or an existential: an `[NSRect]` or `[CGFloat]`, a `CGRect` compared through `Equatable` in a closure, a CGFloat boxed into `Any` (`fromValue`, `setValue(_:forKeyPath:)`, `as NSNumber`), a CGFloat key in a `Dictionary` or `Set`, or a stored property or enum associated value of a geometry type (CGFloat, NSSize, NSEdgeInsets and the like: Swift's field metadata of the holding type names CGFloat; keep Doubles, as `StoredSize`). Convert to `Double` at once (`Double(f.origin.x)`) and pass `NSNumber(value: Double)` to Core Animation. The `host` section of the Mac job of `.github/workflows/macos.yml` checks the rule after it builds `libhost.a`: `scripts/macos-overlay-check.sh platforms/macos/targets/arm64mac/libhost.a platforms/macos/targets/arm64mac` (the stubs that `scripts/macos.sh host` copies there from the Mac's SDK) fails and prints each symbol no stub exports, and prints a note for a re-exported library that is in no stub (its symbols count as not exported). `--self-test` runs the rule on the fixtures of `tests/macos/overlay-check/` on Linux. Linux has no swiftc, so no Linux step sees the symbols of `libhost.a`; `--source` (in the `macos-artifacts` step of `scripts/ci.sh`) flags the usual cause in the Swift source instead: a geometry type as the element, key or value of an Array, Dictionary or Set, or as the type of a stored property or an associated value. It does not see a CGFloat boxed into `Any` or passed to a generic function.

A reply is a boxed function, as on the web platform: the host calls it with `{ model, env, status, headers, body, time, value }` and keeps the model it gives. Tasks (`ctx.run!`, `ctx.at(...).run!`, task nodes such as `<boink:effect>`, `Ctx.access!`) run on the fibers of the DVUI scheduler under the adapter, on the main thread (M9; `tasks.zig`); `scripts/hosted-check.py` checks that the web, desktop and DVUI hosts define `roc_settle`, and the macOS platform declares it.

### 1.7 The engine adapter (T13)

`platforms/macos/engine/` is the Zig engine adapter: the shared engine (`hostlib/engine`, not changed) with `.tree` output, built as `libboink_engine.a`. `boink_engine.h` is the C ABI; the Swift host imports it. `ops.zig` and `root.zig` are the source of the header.

| Part | File | Content |
|---|---|---|
| Adapter | `adapter.zig` | `Adapter(R)`, generic over the Roc ABI: the engine options, the op buffer writes, C5, the replies of stage 1 |
| Library | `root.zig` | `Adapter` over the glue; the Roc runtime symbols (`roc_alloc` and the others, over libSystem `malloc`); the hosted functions of `Host.roc`; the C entries |
| Tasks, workers | `tasks.zig`, `workers.zig` | the task layer on the DVUI scheduler (M9, HTTP wait tokens M12); the worker pool and its stop and crash containment (M18) |
| Test host | `linux_host.zig`, `scene_eval.zig`, `anim_eval.zig`, `test_root.zig` | the Linux test target (M0): a recording sink, the step and spec modes, scene and keyframe evaluators; test entries are in `boink_engine_test.h` and cost the release library 0 B |
| Records | `ops.zig`, `boink_engine.h` | the 48-byte `boink_op` (ten `uint32_t`, then `uint64_t block` at byte 40) and its codes |
| Glue | `roc_platform_abi.zig` | `roc glue platforms/blitz/glue/ZigGlue.roc` of `platforms/macos/main.roc` |
| Tests | `adapter_test.zig`, `nm_check.zig` | the T4 replay on the adapter with a fake Roc; the symbol check of the aarch64-macos library |

Engine options: sets on, gates off, the convention check a start flag (`BOINK_START_CHECK`), no style groups, the animation hooks `intro`, `leave`, `revive`, `flip` and `onLeave` (M14), the `startAwait` hook (M10), and a mount does not write a false boolean [source: platforms/macos/engine/adapter.zig:25-28, :113-125]. The leftover `hint_quiet` option is removed (2026-11-28; the engine has read none since C4c).

| Entry | Use |
|---|---|
| `boink_engine_start(flags, len, start_flags)` | once: `roc_init`, `roc_view`, compile, mount the root |
| `boink_engine_dispatch(block, handler, data, len)` | an event: the block handle (`uint64_t`, the `block` of the node's CLONE), the index of its HANDLER record |
| `boink_engine_fire(block, sub, data, len)` | a subscription (a SUB record) |
| `boink_engine_timer(id, now_ms)` | a TIMER record is due |
| `boink_engine_ops`, `boink_engine_arena`, `boink_engine_ops_clear` | the batch of the last entry |
| `boink_engine_render` | `View.render` of the model (scripted runs, the replay law) |
| `boink_engine_left(block)` | the end of an outro: `Engine.left` makes the REMOVE of a leaving block (M14) |
| `boink_engine_http_done`, `boink_engine_work_done` | an HTTP answer (M12), the delivery of the worker answers waiting (M18) |
| `boink_engine_check_report`, `boink_engine_live`, `boink_engine_live_blocks`, `boink_engine_deinit` | the check, liveness, the end |
| `boink_host_fatal`, `boink_host_log`, `boink_host_now`, `boink_host_http_start`, `boink_host_http_cancel`, `boink_host_work_wake` | the host callbacks Swift defines (the clock, M9; HTTP, M12; the worker wake, M18) |

| Condition | What the records give |
|---|---|
| C1 | a CLONE makes nodes from the template's PROTO and ATTRDEF records; the mount writes follow; the applier makes views at the batch end (M2) |
| C2 | a SLOT with d=1 names a list's child template; a row is a CLONE of it, the handle range base .. base + n protos - 1; MOVE and REMOVE of a row stay in its range |
| C5 | no ON record: the `block` field of CLONE is the block handle (64 bits: the index in the low 32 bits, a 21-bit generation above; keep it whole), the template's HANDLER records name the handlers |
| SLOT kinds | `boink_engine.h:136-146` names kinds 0, 1, 2, 4, 5, 6, 16 (`BOINK_SLOT_DERIVE`) and 17 (`BOINK_SLOT_AWAIT`, named 2026-11-28; a test pins the values to the engine's). The engine's slot kinds 16 (a derived value, K1 and K2) and 17 (an await block) reach the SLOT records too [source: hostlib/engine/compile.zig:1284-1285]. The applier must accept them as anchors with no view (1.8); use the names, not the numbers |
| C3 | a lazy list (`Mac.each_lazy`, T13b): the `list` children are the `row` elements that are mounted; the LAZY record gives the table's row count (`len`), the range and the pinned place. The table has one row for each place, and a row that is not mounted is a placeholder. The host asks the engine for the rows in sight (`boink_engine_lazy_range`); no value is in points (`boink_engine.h`) |

Commands: `tools/zig/zig build macos-engine` (default target `aarch64-macos.15.0`; `-Dtarget` and `-Dmacos-optimize` change it) and `tools/zig/zig build macos-engine-test` (on any machine).

Lazy lists (C3, T13b). `Mac.each_lazy(props, lens, key, opts, item)` is a `list` over `Lift.each_lazy`. The model holds no window: the host owns it. The adapter code does the following:

| Part | What to do |
|---|---|
| LAZY record | the table's length (`len`), the range `[start, end)`, the pinned place, the anchor shift and the index of the range handler's SUB record |
| table index | the mounted rows in order are the places `start` to `end`; every other place is a placeholder |
| rows in sight | ask the engine for the rows in sight and `overscan` rows past each edge (`boink_engine_lazy_range`), once the run loop is idle after the visible rows or the row count changed (A5) |
| insert or remove outside the range | `noteNumberOfRowsChanged` and a reload of the rows in sight, or `reloadData` above 64 changes (A6) |
| focus | the row of the first responder is the pin (`boink_engine_lazy_pin`), so the focused row stays mounted when it scrolls out (spec `examples/macos/focus/specs/pin.scm`, steps `focus`, `blur`, `expect-focused`) |
| anchor | a list write that moves the first row in sight reports the shift; the host keeps that row where it is |
| `ctx.scroll_to!` | `boink_engine_lazy_find` gives the place of a key, then the table scrolls |

The `.boink` form (docs/TEMPLATES_DESIGN.md 5.13). A `.boink` app writes the lazy list as a keyed each with `lazy` in a `list`:

```
<list>
	{#each contacts as c (c.id) lazy onrange={|r| shown = r}}
		<row><text>{c.name}</text></row>
	{/each}
</list>
```

| Part | Rule |
|---|---|
| Model | `shown : Lazy.Shown` for `onrange=`, when the app reads the rows in sight |
| Place | the each is the only child of a `list` (`LAZY PLACE` if not) |
| Tests | golden `tests/boink/target_macos_lazy`; `zig build macos-engine-test` and `macos-linux-spec` (the Linux test host) replay the records of the lazy slot |
| `keep_if` | `{#each contacts.keep_if(\|c\| matches(query, c)) as c (c.id) lazy}`: the places count the kept rows |
| App (LW7) | `examples/macos/contacts`: 10,000 contacts, a `text-field` search (`bind:value={query}`), the lazy list in a `list`, a row `onselect` selection (an outer field `sel`), a detail pane with a rename field. `zig build boink-test` runs `boink check` on it (with `roc check`); `specs/search-select.scm` runs on both test hosts (M6: `scroll`, `expect-rows`, `expect-views`). The web twin `examples/contacts` runs in the browser suite |

### 1.8 Features added since 2026-11-24, and what a macOS host does for each

The shared parts changed a lot after the first version of this brief. Most changes need nothing from the macOS host: the adapter takes the shared engine as it is. The table says, per feature, what the macOS host does, as built, and what is open. "Must" is a rule for any change to the host.

| Feature | Plan row, doc | State on macOS | macOS host |
|---|---|---|---|
| Consolidation: `focus_keyed`, the `each_with` fingerprint, the `Html` gates and `quiet` are gone | C1 to C5, `docs/BOINK_CONSOLIDATE.md` | nothing to port: the adapter has gates off and no quiet path | Must: nothing. `BOINK_MODE_QUIET` (2) stays valid with UP only (`on_select`) [source: hostlib/engine/compile.zig:117-128] |
| DVUI labels (the view lowering writes label scopes) | DL, `docs/BOINK_SCHEMA.md` 20 | not used: macOS takes the op list (`lowering` is the default `ops`) | Must: nothing |
| Write-set ids: handler write sets are `u32` set ids (`writeSet`, `joinSets`), no ABI change | H1 | in the engine; a reply keeps its set as a `u64` (`Reply.deps`) [source: platforms/macos/engine/adapter.zig:325] | Must: keep `deps` opaque. Later: read pages (H3, not built) change the engine only |
| Run-time write sets: an `arm <mask>` report narrows the set of a handler | V0 to V4, `docs/BOINK_RUN_WRITES.md` 3 | works: `Ctx.say!` kind 10 reaches `roc_edit` and the engine | Must: keep `roc_edit` as it is |
| Explicit handler parameter: `onclick={\|_\| ...}`, `oninput={\|e\| ...}`; no implicit `event` | HP, `docs/TEMPLATES_DESIGN.md` 4.5 | the macOS examples use it | Must: write every new handler this way; a handler without `\|...\|` is the boink error `HANDLER PARAMETER` |
| Handler bodies are Roc blocks (`match`, `if`, `for`, `var`); boink rewrites only the write leaves | R0, R1, `docs/BOINK_HANDLER_BODIES.md` 3, 9 | boink only | Must: nothing in the host. Use `match` freely in `.boink` handlers |
| Derived values: op 16, a slot of kind 16 holding its table; `View.computed` (L3) mounts a child that the engine compiles at run time | K1, K2 (done); K3 `{@derived}` in boink (not built), `docs/BOINK_CONSOLIDATE.md` 11 | in the shared engine; no macOS app makes one | Done: the applier accepts a SLOT of kind 16 as an anchor with no view; a run-time template comes as a TEMPLATE record before its first CLONE, as any other [inferred: hostlib/engine/engine.zig:186-190, :942] |
| Await blocks: `{#await}`, op 17, `View.Await`, `ops` takes the settle argument | AW0 to AW7, `docs/BOINK_TASK_WRITES.md` 4.3 | built (M10, `273f05b`): `.awaits = true` in the schema | Done: the adapter's `startAwait` hook makes the pending part's block the owner of the await's task (a freed block cancels it, R6); `Host.settle!` (`roc_settle`) hands the settled part's table to `Engine.settle`; `roc_view` lowers the part with `Template.settled_await_checked`; the applier takes SLOT kind 17 as an anchor with no view and the parts as ordinary CLONE and REMOVE records. Examples: `search`, goldens `target_macos_await` and `target_macos_await_each`. AW9.1 (`ef71dae`: the await start gets the model, env and depth of its call) needed no host change |
| Task writers: a task gets `io : Io({})` and one opaque `Writer(T)` per written place (`ctx.at(p).run!(\|io, w\| ...)`); no `Io(T)` task form | X2, X2b, Y0, Y0b; `docs/BOINK_TASK_WRITES.md` 3 and its user decisions | built (M9, `809dd73`): `tasks.zig` | Done: `Host.write!` maps `mode >> 8` (the writer tag) to the writer's set id; a task keeps one `u64` (a set id, or its writer list in bits 32 and up); a child task keeps its parent's list (`docs/BOINK_TASK_WRITES.md` 3.3) |
| Animation bits in the `.tree` output: a template knows its `ANIM_*` bits | E8a (done), `hostlib/engine/compile.zig:137-141, :473-475` | built (M14 to M16) | Done: the hooks `intro`, `leave`, `revive`, `flip`, `onLeave` and the entry `boink_engine_left`; the records INTRO, LEAVE, REVIVE, FLIP (`docs/ANIMATION_DESIGN.md` 4.6); `packages/macos/MacAnim.roc` and `.engine` in the schema (`docs/ANIMATION_ENGINES.md` 6.4); the Core Animation player `host/Anim.swift` (reduced motion gives duration 0). A windowed each plays no animation (`docs/ANIMATION_DESIGN.md` 4.7); the engine rule for rows mounted by scrolling is open (1.3b) |
| `.scm` specs: one spec format and runners for the native TestHost, web, desktop, DVUI and now macOS | SP0 to SP3 (done), SP3b to SP6, `docs/BOINK_SPECS.md` | built (M3, 6.3): the fifth runner | Done: the Linux test host and the Swift test host read the canonical step lines of `Emit.driver` (host `macos`); `scripts/macos.sh spec APP NAME`. Upstream's `expect-dump` is not used: structure-only dumps (O5) |
| Size record: `perf/sizes.tsv`, CI step `sizes` | BM0, BM1, BM1r, `docs/BOINK_BENCHMARKS.md` 3, 4 | no macOS row; web wasm only | Must, for a shared-part change: the `sizes` step passes (4.2). A macOS row is not planned. Test code (step and spec modes, counters, evaluators) adds 0 B to the release library: it is injected by `-Dmacos-test-entries` and `-D BOINK_TEST` |
| Lazy list in `.boink`: `{#each ... lazy}`, `keep_if` | WN2, WN5, `docs/TEMPLATES_DESIGN.md` 5.13 | built (M6) | Done: the Swift side of 1.7 |
| HTTP: `Http.send!`, `ctx.get!` | `docs/gpu/DESIGN.md` 5.3 kind 1 | built (M12, `b1dd20a`) | Done: URLSession off the main thread in `Http.swift`; the timeout and the cancel are the scheduler's; answers enter by `boink_engine_http_done` as a turn of their own; test builds simulate HTTP (`stub-http`, `run-effect`) |
| Workers: pure Roc jobs | `Worker.roc`, deviations W1 to W10 | built (M18, `bb4e626`, `de14d79`) | Done: a pool of background threads (`workers.zig`), answers by `boink_host_work_wake` and `boink_engine_work_done`. The Roc runtime counts references atomically for every value a host sees, which makes a shared job safe |
| Surface and overlay | upstream `ui-surface`, `ui-overlay` | built (M19 a, c, `f75afa6`) | Done: `Drawing.swift` with Core Graphics, a `shader` event at each batch's end, `expect-surfaces`, `expect-scene`; Metal is not taken |
| Media: `prefers-color-scheme` | `<boink:media>` (Q6b) | built (M20a, `83129d6`) | Done: `Host.reportMedia` tells each media SUB `dark` or `light` once and on each change of `NSApp.effectiveAppearance` |
| Storage, file read and save | `core.Stored`, `platforms/macos/host/Files.swift` | built (M11, M13, `b47dd140a`, after the date of this brief) | Done: the engine's store (`hostlib/store.zig`) answers the `Call` kinds 70 to 77 and 80 to 84, and `Files.swift` keeps the store in UserDefaults |

## 2. Your role and working method

The repository owner asks for this method. Follow it.

- You act as a manager. You plan, dispatch subagents, coordinate, review and integrate. You do not implement large parts yourself.
- Use the expensive model sparingly: Opus 5.5 at medium effort (model id `claude-opus-5-5`), only for design decisions, hard debugging and the final review of each PR part.
- Give routine work to cheaper models: `claude-sonnet-5-5` for implementation, `claude-haiku-5-5` for search and mechanical edits.

| Work | Model | Examples |
|---|---|---|
| Plan, design decisions | `claude-opus-5-5`, medium effort | the key design (C4), effects stage 2 after T4f, a change to the shared engine |
| Hard debugging | `claude-opus-5-5`, medium effort | a crash across Swift, Zig and Roc; a layout loop |
| Final review of each PR part | `claude-opus-5-5`, medium effort | the applier against C1, C2, C6; each engine change |
| Implementation | `claude-sonnet-5-5` | Swift applier and views, an example as `.boink`, a test driver, a benchmark counter |
| Search, mechanical edits | `claude-haiku-5-5` | find an upstream API, licence header lines, `UPSTREAM.md` rows, log triage |

Good practice:

| Rule | How |
|---|---|
| One heavy job at a time | one `zig build`, `swift build` or `roc build` at a time; no parallel builds from subagents |
| A time limit on every test driver and run | `timeout` (GNU coreutils `gtimeout` on macOS) around each run; a step limit in each scripted driver, so an endless loop cannot grow memory |
| Measure before you change | record the number (ms, op count, AppKit call count) before a performance change, and after |
| A test that fails without each change | for each fix, revert it once and show that its test fails; say so in the PR |
| Temporary files | in the repository's `.tmp/` (it is in `.gitignore`), not in system temp directories |
| Small commits | one part per commit; each commit builds |
| Brief each subagent fully | paths, the C-condition it serves, the gate, what not to touch (1.5, 4.2) |

## 3. Success criteria (definition of done)

All of these, or a deviation explained in the PR.

| # | Criterion |
|---|---|
| S1 | Every example of roc-native-macos, at the latest upstream commit when you start, is written again for the boink macOS platform with `.boink` templates (3.1). Logic may stay in `.roc` files; not all code has to be in `.boink` |
| S2 | (removed 2026-11-28: L3 for macOS is out of scope) |
| S3 | The Mac benchmark (3.3) runs and the PR reports its numbers. A failed pass rule is a finding in the PR; the PR does not block on it |
| S4 | Conditions C1 to C6 (3.4) are met, or a deviation is explained |
| S5 | Each example opens its window and does what its upstream version does (its upstream specs `tests/specs/*.scm` say what; `demo.scm` is the demo) |

Should, not a blocker: a scripted run per example, ported from upstream's specs `tests/specs/*.scm` (for example `(click (button "+"))`, `(expect-visible (text "2"))`, `(expect-dump (window ...))`), with a step and time limit, and its expected dump in the repository. Upstream moved its tests from `tests/*.script` and `.expected` files to these specs after `15f3a0e`.

### 3.1 The examples

Upstream at `15f3a0e` (2026-11-24) had 9 examples and 2 benchmarks [source: gh api repos/lukewilliamboswell/roc-native-macos/git/trees/15f3a0e]. At `1b4142f` (2026-11-25, the commit of T10) it has 12 examples and the same 2 benchmarks: `player`, `starter` and `visualizer` are new [measured: a clone at `1b4142f`]. Check the list again at the latest upstream commit when you start (`gh api repos/lukewilliamboswell/roc-native-macos/contents/examples`, and `.../contents/bench`), and add a row for each new example.

| Upstream | Here | Form | Main features | Needs |
|---|---|---|---|---|
| `examples/counter_l3` | `examples/macos/counter` | `.boink` | one state, 3 buttons | stage 1 (first app) |
| `examples/todos` | `examples/macos/todos` | `.boink` | add, toggle, filter (segmented), delete, count; a keyed list | stage 1; benchmark app |
| `examples/about` | `examples/macos/about` | `.boink` | `asset_image` (PNG and PDF from `assets/`), segmented control, text styles, the app icon | assets in the bundle |
| `examples/stopwatch_l3` | `examples/macos/stopwatch` | `.boink` | an interval only while running (`<boink:every>` under a condition in the `.boink` form), laps list, monospaced digits, default button; a reload test | timers; storage for the reload test [inferred] |
| `examples/gallery` | `examples/macos/gallery` | `.boink` | tabs over 4 pages, dropdown, slider, text area, symbols, progress bars, text styles, semantic colours named under the pointer (hover), Command-N and Command-K shortcuts | keys (C4), hover |
| `examples/contacts` | `examples/macos/contacts` (also `bulk`) | `.boink` | 10,000 contacts in a lazy `table_list`, search filter, selection, detail pane | windowed list (C2, C3). The template exists (LW7, `boink check` on Linux): the `.boink` window form with `keep_if`; T14 makes it run |
| `examples/http-fetch` | `examples/macos/http_fetch` | `.boink` | URL field, Fetch and Cancel, a new Fetch supersedes the old one, timeout, status, size and start of body | HTTP (stage 2), task cancel |
| `examples/file-inspector` | `examples/macos/file_inspector` | `.boink` | open panel, Finder drop, file handles (not bytes), SHA-256 digest, preview, save panel | files (stage 2), drop |
| `examples/workers` | `examples/macos/workers` | `.boink` | off-main-thread jobs (Mandelbrot bands), cancel, crash containment, timeout, `on_cancel: Finish`, file read, a kept preparation | long tasks; expect a deviation (3.4 note) |
| `examples/player` (new at `1b4142f`) | `examples/macos/player_tpl` | `.boink` | play a chosen, dropped or bundled audio file; transport, a 10-band equalizer, levels; the host's `Audio` session through ports | audio (`host/Audio*.swift`, not taken in T10); expect a deviation |
| `examples/starter` (new at `1b4142f`) | `examples/macos/starter_tpl` | `.boink` | a music starter app: playback, lyrics over reactive visuals (Command-L), an export worker; app logic in `logic/` | audio, drawing surfaces (`ui-surface`, `ui-overlay`, not taken in T10), workers; expect a deviation |
| `examples/visualizer` (new at `1b4142f`) | `examples/macos/visualizer` | `.boink` | drawing at the display's pace: scope, echo trail, bands, Metal shaders and their errors, audio and picture sync | drawing surfaces and Metal (`host/Drawing.swift`, `host/Surface*.swift`, not taken in T10), audio; expect a deviation |
| `bench/rows` | `examples/macos/bench_rows` | `.boink` | N rows (100,000 and more) in a lazy list or a full list, search, selection, a 100 ms tick on a few rows; N from storage at launch | benchmark app; windowed list; storage at boot |
| `bench/grid` | `examples/macos/bench_grid` | `.boink` | N by N fixed-size boxes, hover makes a cell hot, a one-shot timer per cell cools it; the frame fast path | benchmark app; hover; many timers |

`about` and `stopwatch` are `.boink` apps like the rest (user decision 2026-11-28; the plan had them as L3).

State of the rows (2026-11-28): built and checked on both test hosts: `counter`, `todos`, `about`, `gallery`, `contacts` and `bulk`, `http_fetch`, `workers` and `worker_limits`, `bench_rows`, `bench_grid`, plus the apps that cover engine features, not an upstream example: `ticker` (an interval), `tasks`, `search` (`{#await}`), `fade` (animation), `appearance` (media). `visualizer` has the Scope, Echo, Bands and Shaders modes (shaders on the `fallback` path); its Gallery mode waits for audio and files. Not built: `stopwatch` (M11), `file_inspector` (M13), `player_tpl` and `starter_tpl` (M19 b and d; 1.3b).

Note on `workers`: upstream runs each job in a worker instance with its own heap and a crash guard [source: upstream docs/architecture.adoc:536-688]. Here a job is a pure Roc function on a pool of real background threads that share the process heap, with a stop at the next allocation, a timeout and a crash that loses only its job (M18). The deviations W1 to W10 are in `platforms/macos/UPSTREAM.md`.

### 3.2 L3 rules

Removed (2026-11-28): L3 for macOS is out of scope. `examples/macos/counter_l3` (L3) stays as a compile check.

### 3.3 Mac benchmark

From `docs/TEMPLATE_TARGETS.md` 5.5.

| Item | Content |
|---|---|
| Apps | upstream `bench/rows`, `bench/grid`, `examples/todos`; here the `.boink` versions of 3.1 |
| Split per turn | engine ms, apply ms, layout ms, on both stacks (upstream: `ROC_BENCH=1` [source: upstream host/Host.swift:160-171]) |
| Counters, both stacks | `makeView`, constraint activations, `insertRows`, `removeRows`, `moveRow`, `stringValue` sets |
| Scenarios | mount 1,000 rows; type 1 character in a field in a 1,000-row list; swap 2 rows; toggle a filter; scroll a lazy list of 100,000 rows; the 10k frame grid |
| Also | time to first window, RSS, binary size |
| Pass rule | AppKit mutation counts equal or lower than upstream; total per turn at most 1.2 times upstream; engine plus apply under 2 ms at 1,000 rows |
| Runs | same Mac, release builds, power adapter on, 5 runs per scenario, report the median and the spread |
| On a fail | a finding in the PR with the numbers and the likely cause; not a blocker |

Add the upstream counters in a local patch of your upstream checkout only; do not send that patch upstream as part of this work.

### 3.4 Conditions C1 to C6

Full text and sources: `docs/TEMPLATE_TARGETS.md` 1.5.

| # | Condition | Check on the Mac |
|---|---|---|
| C1 | Nodes at CLONE; views and constraints at batch end, or when the table first asks for the row | `makeView` count equals the views in sight; constraint activations per mounted row do not grow with the hole count |
| C2 | Lazy rows addressed by a handle range; writes to rows not in sight go to a values array, no Node | 100,000 rows mount with views only for the rows in sight |
| C3 | Windowed lists use a start index and a row count, no px spacers or filler rows | `numberOfRows` equals the list length; no filler row in the table |
| C4 | Keys have a new design. T11 chose the schema attribute: a `shortcut` element with a typed `keys` attribute and a `key` event (docs/BOINK_SCHEMA.md 21.2); the applier matches each key event against it before AppKit does | gallery: Command-N and Command-K work; a field still gets its normal keys |
| C5 | ON is folded into CLONE in the macOS adapter | 0 ON ops for a 1,000-row mount |
| C6 | An equal value write is skipped; paint-only batches skip the sync | typing in a field: the caret does not move, the focus stays |

## 4. Deliverable: one PR

### 4.1 Content

One PR to roc-shpadoinkle with:

| Part | Paths |
|---|---|
| Frontend | `packages/macos`: the vocabulary (`Mac.roc`), the schema (`boink.zon`), the encoders and their `expect`s |
| Platform | `platforms/macos`: Roc platform (`main.roc`), Zig adapter (`engine/`), Swift backend (`host/`), licence files, `UPSTREAM.md`, `README.md`; `scripts/macos.sh` |
| Examples | `examples/macos/...` (3.1) and their scripted runs |
| Benchmark | the benchmark driver and its results table (in the PR description, and in `platforms/macos/README.md`) |

### 4.2 Changes to shared parts

A change to `hostlib/engine`, `packages/core`, `packages/html`, `platforms/web`, `platforms/blitz` or `zig/boink` goes in the same PR. Keep such changes few and small. For each one, the PR description gives:

| Field | Content |
|---|---|
| Why | the macOS need, and why the macOS adapter cannot do it alone |
| Web host | what changes for it (normally nothing) |
| Desktop host | what changes for it (normally nothing) |
| Evidence | `zig build boink-test` passes (every HTML golden unchanged, or each change explained); `zig build test` passes; the CI step `sizes` passes (`scripts/perf-record.sh sizes`: every web size within its budget in `perf/sizes.tsv`; an intended change under budget updates the record in the same commit, over budget goes to the repository owner first: rule BM1r). For a change that must not touch web output, also give the SHA-256 of the release wasm of TodoMVC, jsbench and stress before and after |

`scripts/ci.sh` uses `systemd-run` and runs on Linux only. Say in the PR which checks you ran on the Mac; the reviewer runs `scripts/ci.sh` on Linux.

Do not change `docs/BOINK_WRITES.md` or the DVUI parts.

### 4.3 PR description template

```markdown
## macOS frontend and platform (POC)

Upstream roc-native-macos commit used: <sha> (date)
Base of this branch: <sha>

### What is in it
| Part | Paths | State |
|---|---|---|
| Frontend | packages/macos | |
| Platform | platforms/macos, scripts/macos.sh | |
| Examples | examples/macos/... | |

### Success criteria
| # | Criterion | Result | Evidence |
|---|---|---|---|
| S1 | every upstream example as a .boink app | | |
| S3 | benchmark | pass / fail (finding) | table below |
| S4 | C1 to C6 | | |
| S5 | each example does what upstream does | | |

### Examples
| Upstream | Here | Form | Runs | Scripted run | Deviation |
|---|---|---|---|---|---|

### Conditions C1 to C6
| # | Met? | How | Deviation and reason |
|---|---|---|---|

### Benchmark (median of 5, same Mac: <model, macOS version>)
| Scenario | Upstream engine/apply/layout ms | Here engine/apply/layout ms | AppKit counts upstream / here | Pass? |
|---|---|---|---|---|
Time to first window, RSS, binary size: ...

### Changes to shared parts
| File | Why | Web host | Desktop host | Evidence (goldens, wasm SHA-256 before/after) |
|---|---|---|---|---|

### Probe T4f (fibers under the AppKit run loop)
Result, numbers, and the effects stage 2 decision.

### Open questions answered
(the list of section 6.2, one answer each)

### Feedback
(the checklist of section 6.1)

### Tests that fail without their change
| Test | Change | Shown to fail when reverted? |
|---|---|---|
```

## 5. Steps

### 5.1 Environment on the Mac

| Tool | Version | How |
|---|---|---|
| macOS | 15 or later, Apple silicon | |
| Xcode command line tools | current (Swift 5.9 or later [inferred]) | `xcode-select --install`; check `swiftc --version` |
| Zig | 0.17.0 (`build.zig.zon` `minimum_zig_version`; `scripts/fetch-tools.sh` ZIG_VERSION) | `scripts/fetch-tools.sh` is Linux only; download `zig-aarch64-macos-0.17.0` from ziglang.org into `tools/zig`, or extend the script for Darwin (a change in the PR) |
| Roc | nightly `2026-12-31-c54e76d` (`.roc-version`) | from https://github.com/roc-lang/nightlies/releases, the macOS Apple silicon asset of that tag, into `tools/roc` |
| GNU coreutils | for `gtimeout` | `brew install coreutils` |
| gh | any | to read upstream |

If `.roc-version` changed after this brief, use the value in the file.

### 5.2 Build and run

The commands are those of `platforms/macos/README.md` and `scripts/macos.sh`; the sections of the runner job are in 1.3a.

| Action | Command |
|---|---|
| Build boink | `tools/zig/zig build boink` (gives `zig-out/bin/boink`) |
| boink tests (HTML goldens) | `tools/zig/zig build boink-test` |
| Encoders | `tools/roc/roc test packages/macos` |
| Engine adapter | `tools/zig/zig build macos-engine` (on the Mac, native) |
| Engine adapter tests (any machine) | `tools/zig/zig build macos-engine-test` (CI step `macos-engine`) |
| Upstream import check | `scripts/macos-upstream-check.sh` (CI step `macos-upstream`) |
| Host (Swift and engine into `platforms/macos/targets/arm64mac/libhost.a`) | `scripts/macos.sh host` |
| Check an app | `zig-out/bin/boink check examples/macos/counter/app.roc` |
| Build an app | `scripts/macos.sh build counter` (`boink build` against `targets/arm64mac`, into `.tmp/macos/counter`) |
| Run an app | `scripts/macos.sh build counter` (against the release host), then `.tmp/macos/counter`; there is no `run` command |
| Linux test target | `tools/zig/zig build macos-linux-test` and `macos-linux-spec` (1.3a) |
| Test host, an app on the Mac | `scripts/macos.sh host test`, `build APP`, `app APP` or `spec APP NAME` |
| Bundle | `scripts/macos.sh bundle APP` |

Wrap each run in `gtimeout` while you test. The step list of section 5.3 below is the original plan; the state is in 1.3.

### 5.3 Order of work

| # | Work | Gate | Model |
|---|---|---|---|
| 1 | Read 1.5; check 1.3 and 1.8; check upstream for new commits and examples (3.1) | a plan with one row per example | Opus |
| 2 | Probe T4f: one fiber task that yields across a `Timer` callback in a running `NSApplication`, then resumes and ends (TEMPLATE_TARGETS 5.2 T4f) | 100 runs, no crash; stack size and switch cost [measured]; the effects stage 2 decision | Sonnet builds, Opus decides |
| 3 | Make the host build: Swift compile, Zig engine, link | `scripts/macos.sh host` passes | Sonnet; Opus for link or ABI failures |
| 4 | Counter (`counter`) | window opens; +, -, reset work; scripted run passes | Sonnet |
| 5 | Todos (`todos`) | add, toggle, filter, delete, keyed moves; a field keeps focus and caret (C6) | Sonnet; Opus reviews C1, C5, C6 |
| 6 | Benchmark apps (`bench_rows`, `bench_grid`) and the counters on both stacks | C2, C3 checks of 3.4; the benchmark table (3.3) | Sonnet; Opus reviews the numbers |
| 7 | (removed 2026-11-28: L3 apps are out of scope) | | |
| 8 | Effects stage 2 as decided in step 2: storage, HTTP, files; tasks in the writer form (`io : Io({})`, `Writer(T)`, 1.8) | `http_fetch`, `file_inspector` run | Opus designs, Sonnet builds |
| 9 | The rest: `gallery` (keys, C4; hover), `contacts`, `workers` | S1, S5; deviations written | Sonnet; Opus for C4 |
| 10 | Final review of each PR part; shared-part evidence (4.2); PR description (4.3) | every criterion of 3 has a result | Opus |

Stop and ask the repository owner if a step needs a change to the shared engine that changes the web or desktop output.

## 6. Feedback

### 6.1 Checklist (put the answers in the PR)

| Item | Answer |
|---|---|
| Host builds (yes or no; the log of the first failure) | |
| Fixes needed to compile the Swift written on Linux (count and kind) | |
| Counter runs | |
| Todos runs: add, toggle, filter, delete, keyed moves | |
| A text field keeps focus and caret while typing | |
| A list of 1,000 rows scrolls; a lazy list of 100,000 rows scrolls | |
| One wrong typed attribute gives a `roc check` error at the `.boink` line | |
| One unknown element or attribute gives a `boink` error at the `.boink` line | |
| Time to first window | |
| Crashes, with their logs | |
| What in this brief or in `platforms/macos/README.md` was wrong or hard | |

### 6.2 Open questions to answer in the PR

| # | Question |
|---|---|
| O1 | T4f: do fibers work under the AppKit run loop? Which route for effects stage 2 (the desktop fiber scheduler, or Swift effects from upstream)? **Answered (M5, M9):** yes; the DVUI Zig scheduler runs under the adapter on the main thread (the probe job `probe`, then `tasks.zig`), and Swift only performs I/O. |
| O2 | C4: T11 chose a schema attribute (`<shortcut keys={[Cmd(N)]} onkey={...} />`, docs/BOINK_SCHEMA.md 21.2). Did it work as designed? What did the applier need for it? |
| O3 | Linking: Xcode SDK, or upstream's `.tbd` stubs (an app links on any system)? **Answered (M1):** the Mac's own Xcode SDK; `scripts/macos.sh host` makes the `.tbd` stubs and a minimal sysroot, none downloaded or shipped. |
| O4 | Element names without the `ui-` prefix (TEMPLATE_TARGETS 3.5): keep them? |
| O5 | `workers`: what was ported, what was not, and what engine work would close the gap? |
| O6 | Benchmark: did the pass rule hold? If not, where does the time go (engine, apply, layout)? |
| O7 | Did the shared engine, core or boink change? If yes, the evidence of 4.2 |
| O8 | Did upstream change after the commit in `UPSTREAM.md`? What did you take from it? |
| O9 | Binary size and time to first window against upstream |
| O10 | Can the upstream specs (`tests/specs/*.scm`, with `expect-dump`) run on this platform as they are, or is a new dump format better? Boink now has its own `.scm` format (roc-signals syntax plus Boink checks, `docs/BOINK_SPECS.md` 1, 3) with four runners. **Answered yes (user, 2026-11-28):** a fifth runner on the engine adapter, as the DVUI driver (`platforms/dvui/host/specsteps.zig`) reads the canonical step lines from `Emit.driver`; plan row T17s of `docs/TEMPLATE_TARGETS.md` (after T17 and SP3b). |
| O11 | What did T18 (animation) and AW6 step 6.5b (`{#await}`) need from the adapter, beyond 1.8? Only if you started them |

## 7. Licence

roc-native-macos is under the Universal Permissive License (UPL) 1.0; its engine modules come from roc-signals, also UPL 1.0 [source: upstream README.md:117-121]. The rules of `docs/TEMPLATE_TARGETS.md` 3.6 apply:

| Item | Rule |
|---|---|
| `platforms/macos/LICENSE-UPL` | the upstream `LICENSE` as it is, with its copyright line |
| `platforms/macos/THIRD_PARTY_LICENSES.md` | the upstream file, less the entries of parts not copied |
| `platforms/macos/UPSTREAM.md` | the upstream commit; per file: path here, upstream path, kept, changed or dropped |
| Every file taken from upstream (copied or changed) | keep its notice; first comment line `From roc-native-macos <commit>, UPL 1.0 (see platforms/macos/LICENSE-UPL)` |
| A file taken from upstream after handoff | the same rules; add its row to `UPSTREAM.md` |
