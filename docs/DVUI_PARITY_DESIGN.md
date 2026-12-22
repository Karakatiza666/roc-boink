# DVUI parity: design (0.0.8)

Status: design, 2026-12-22 (row DV0). Base: `next-008` at 2bdc2cc3. Decision of the user, 2026-12-22: 0.0.8 unfreezes the DVUI target and brings it to feature parity with the other targets (web, Blitz, macOS, Android, iOS), dev mode included. This document lists the gaps, recommends what goes into 0.0.8, and gives the rows DV1 to DV12. Row DV0B (2026-12-22) adds sections 7 to 10 after the decisions of the user on Q2 and Q3: the op list for release builds (rows DV13 to DV15) and the ports to Linux arm64, Windows x64 and macOS arm64 (rows DV16 to DV21).

Evidence labels: [source] read in the file named; [measured] run on this machine at 2bdc2cc3 (the probes of section 1.3); [inferred] follows from the source, not run.

## 1. Where DVUI is today

### 1.1 The freeze notes

The freeze (2026-11-21) was opened three times before: templates (D2, TEMPLATE_TARGETS 3.4), E8 animation (2026-11-26), and `play:` (K6, 0.0.8). The notes below still say "frozen" or "bug fixes only". DV1 changes each one.

| File | Text today |
|---|---|
| `docs/gpu/DVUI-FROZEN.md` | the freeze record; lines 5 to 9 "frozen ... bug fixes only ... superseded by Blitz" |
| `README.md:108` | "DVUI gets bug fixes only, no new features. For a new desktop app, use Blitz." |
| `docs/dvui/README.md:1-8` | title "(DVUI, frozen)", the Frozen box, the templates exception |
| `packages/dvui/README.md:1-6`, `platforms/dvui/README.md:1-6` | title "(frozen)", the Frozen box |
| `docs/RECIPES.md:619` | "The platform gets bug fixes only; the Blitz platform (recipe 5) supersedes it." |
| `docs/DEVELOPING.md:27` | the DVUI sentence of the platform list |
| `build.zig:1688-1689` | "Frozen since 2026-11-21 (docs/gpu/DVUI-FROZEN.md): bug fixes only." |
| `docs/TEMPLATE_TARGETS.md` D2, 3.4 | the freeze exception and its scope table |
| `docs/COLOR_SCHEME_DESIGN.md:440` | "DVUI is frozen and keeps `Sub("window", "scheme", ...)`. If DVUI comes back, it moves to `"media"`" |
| `docs/DEV-MODEL-KEEP.md:166` | "dvui: Frozen. If it comes back, it takes the desktop's file protocol" (it did: 12.1 of TEMPLATES_DESIGN) |
| `docs/BOINK_MACOS_HANDOVER.md:21` | "DVUI (frozen; its templates are a freeze exception)" |
| `docs/BOINK_CONSOLIDATE.md:68`, `docs/BOINK_WRITES.md:341`, `docs/gpu/blitz-design.md:3513` | history rows; they stay (records) |
| `packages/dvui/boink.zon:8` | "No release yet." (there is a release since REL3) |
| `packages/dvui/boink.zon:443-447`, `tests/boink/err_leave_dvui` | "the leave guard is not on DVUI yet (0.0.5)" (DV4 removes it) |
| `zig/boink/src/new.zig:280` | DVUI's next command is `boink build app.roc`, and `--routes` names Router.push! for a hand-written router (DV2) |
| `scripts/rename-blitz.py:37-38` | a one-time script; stays |

### 1.2 What the freeze note listed and what was done since

| Freeze item | Today |
|---|---|
| Exit animations | Done (E8: outros, revival, FLIP) [source: TEMPLATE_TARGETS 3.4, `platforms/dvui/host/tween.zig`] |
| Release: no URL release | Done (REL3): `roc-boink-dvui-platform` (window host at the root, `headless/`) and `roc-boink-dvui` [source: docs/RELEASING.md 219-223] |
| OS reduced motion | Not done: only `BOINK_REDUCED_MOTION=1` or the driver's `motion` [source: `platforms/dvui/host/loop.zig:503-505`]. GUIDE "Which word works on which target" says "yes" for DVUI: that cell is wrong |
| Ports (macOS, Windows) | Not done: `targets/x64glibc` only [source: `scripts/release-dvui.sh:189`]. `fiber.zig` has an aarch64 switch, which the macOS host uses [source: `.github/workflows/macos.yml:975-992`] |
| CSS M4, renderer, a11y gaps, deprecation removals | Not done. Not parity items (the other targets have no such CSS engine); they stay out of 0.0.8 |

### 1.3 Probes (this row)

| Probe | Result |
|---|---|
| `boink new nd --platform=dvui` | exit 0; prints `cd nd && boink build app.roc` [measured]. macOS prints the same |
| `boink new nr --platform=dvui --routes` | exit 2: "--routes makes a routed app on --platform=blitz\|web, not a dvui app (its routed apps are written by hand, with Router.push!)" [measured] |
| A DVUI app with `routes/` (a page with a `<column>`, a second page, `Router.push!` in a handler), `boink emit Routes` and `boink check` | both exit 0: boink writes `Route`, `Routes` (a `<boink:port name="boink.nav">` and `{#match}`, no HTML element) and the pages in the DVUI vocabulary, and roc checks them [measured] |
| The same app at run time | Navigation does nothing: `platforms/dvui/main.roc:244-245` drops every port send and navigation effect ("Navigation, ports and modals have no desktop meaning") [source] |
| `scripts/dev-dvui.sh` (after `zig build dvui-dev-host`) | exit 0, 24 checks, 6 s: level 2 swap with no build, level 3 model kept over a handler edit, SIGTERM save, `specs 2 2` after build 2 [measured] |

## 2. Gap table

Columns: the feature; what the other targets have; DVUI today; the gap. Then section 3 gives the verdict for 0.0.8.

### 2.1 Templates (layer 2)

| Feature | Others | DVUI today | Gap |
|---|---|---|---|
| Elements, typed attributes, A+ encoders, events, `bind:` | each target its own schema | `packages/dvui/boink.zon`, 11 `.boink` files with `bind:` in goldens and examples [source] | none |
| Components, bindable props, slots, snippets | web, Blitz, macOS, mobile | goldens `target_dvui_comp`, `target_dvui_slots`, `target_dvui_slots_ix`; spec `slots.scm` on the DVUI runner [source: GUIDE 1803, TEMPLATES_DESIGN 469] | none |
| `{@render e}` | every target (D10 of RENDER_VALUE) | `target_dvui_value`, RV14 [source] | none |
| Recursion (stateful) | every target (SR) | `target_dvui_rec`, SR6 [source] | none |
| `{#await}`, delay, item tasks, in a component | web, Blitz, DVUI; macOS without item tasks | `target_dvui_await*` (6 goldens) [source] | none |
| `{#match}` | web, Blitz, DVUI, macOS | `target_dvui_match` [source] | none |
| Lazy lists | every target | `target_dvui_lazy`, `Dvui.each_lazy`, place rule `LAZY PLACE` [source: GUIDE 1356-1374] | none |
| `select=` | every target | one DVUI file uses it [source]; no DVUI golden of its own | test only [inferred] |
| Edit statements (`map`, `keep_if`) | web, Blitz, macOS refresh the named items | DVUI reconciles the list in full for a `map` (view lowering, no field table) [source: GUIDE 1326] | speed only, same result |
| Forms wiring (`valid`, touch, edit, focus) | web, Blitz, macOS: boink wires it | the template calls `F.touch` and `F.edit` itself [source: GUIDE 467] | M; needs the ops lowering (Q2) |
| Keys in a template | html `onkeydown`, macOS `<shortcut>` | L3 only: `Dvui.on_key_down`, `Dvui.shortcut` (`Sub("key", ...)`); the schema has no `key` subscription [source: `packages/dvui/Dvui.roc:1532-1539`, `boink.zon`] | S |
| `<boink:media feature="prefers-color-scheme">` | web, macOS, mobile (`media`) | `<boink:window event="scheme">` only; no `media` kind [source: `boink.zon:452-466`] | S |
| `<boink:media feature="prefers-reduced-motion">` | web | none; reduced motion only from an env variable [source] | S (with the OS read) |
| `<boink:frame>` (each frame, drives `core.Timeline`) | web, Blitz | none ("later: no frame subscription", KEYFRAMES 3) [source]; macOS and mobile: none either | M |
| `<boink:title>`, `persist`, `query`, `task`, `every`, `port` (core) | every target | title: the window title (`tree.zig:632`); storage file shared with Blitz (GUIDE 352); every and task run [source]. `port`: mounts, but no send reaches a host (`main.roc:244`) [source] | port: part of the router (DV3) |
| Production lowering | web, Blitz, macOS: `ops`; DVUI: `view` (D7) | the dev build already uses `ops` (`dvui-dev` schema), the release build does not [source: BUILD_FLAVORS 1.3] | Q2 |

### 2.2 Routing and navigation

A desktop target has routes and a linear history (Back and Forward), as Blitz has. It has no native stack, no sheets and no tabs of the router (those are mobile).

| Feature | Others | DVUI today | Gap |
|---|---|---|---|
| `routes/` (pages, layouts, typed segments, guards, `Route`) | web, Blitz, macOS (port `boink.nav`), Android | compiles and checks [measured]; does not navigate [source] | DV3, M |
| `Router.push!`, `replace!`, `go!`, `reset!`, `load!`, `nav.held` | web, Blitz, macOS, Android | port sends dropped [source] | DV3 |
| Back and Forward gestures | Blitz: Alt+Left/Right, mouse buttons 4 and 5, scroll kept per entry [source: `platforms/blitz/host/src/nav.rs:31,344`] | none | DV3 |
| Start URL from the flags | web (the location), Blitz (the app's arguments, line 1) | `init!` gets the arguments [source]; no URL convention | DV3 |
| `<boink:leave>` and the close dialog | web, Blitz ("Discard unsaved changes?"), Android, iOS | refused (SUBSCRIPTION, `err_leave_dvui`); macOS refuses too [source] | DV4, M |
| File variants `Page.<name>.boink` | `web` (web, Blitz), `mobile`, `android`, `ios`; macOS takes the plain file only [source: `routes.zig:184`] | none: a web+DVUI app cannot share `routes/` | DV5, S; Q1 |
| `boink new --platform=dvui --routes` | web, Blitz | refused [measured] | DV2 |
| Native stack, sheets, tabs, URL schemes | Android, iOS (NV4 to NV12) | not a desktop feature; `--url-scheme` is refused on DVUI (no bundle step) [source: RECIPES 1111] | not a gap |
| `boink.nav` host logic | `platforms/macos/engine/nav.zig`: pure Zig state and text, `std` only, used by macOS and the Android engine [source] | not linked | DV3 reuses it as it is |

### 2.3 Animation

| Feature | Others | DVUI today | Gap |
|---|---|---|---|
| `in:`, `out:`, `transition:`, `animate:flip`, `\|always`, `\|global`, own kinds | every target | yes (E8, `dvui.Tween`) [source: GUIDE 1272-1287] | none |
| `play:` (loops) | DVUI, macOS, Android, iOS (web and Blitz: CSS) | yes (K6, merged) [source] | none |
| `scale` | web, Blitz, macOS, mobile | no: DVUI draws no transform but rotation on labels and icons (freeze note, CSS M4) [source: `tween.zig:646`] | L (renderer); later |
| `blur`, `css` | web, Blitz only | no | not a gap |
| `Spring` | macOS, mobile; not web or Blitz | no | later |
| `stagger`, `per_os`, `pose` | mobile only | error | not a gap |
| `core.Timeline` | runs on any target from a frame source; K4 drives it with `<boink:frame>` on web and Blitz | no frame source | DV7 (with `<boink:frame>`) |
| Reduced motion from the OS | web, Blitz, macOS, mobile | env variable or test driver only [source]; GUIDE says yes (wrong) | DV6, S |

### 2.4 Platform services

| Feature | Others | DVUI today | Gap |
|---|---|---|---|
| Tasks, `Http`, WebSockets, storage, query cache, cookies | every target | yes [source: GUIDE 99-191, 352] | none |
| `Http.open!` transfers, progress, `body_stream` | web, Blitz | "not on DVUI yet" (also not on macOS) [source: `tasks.zig:1766`] | M; later |
| `file_body(id)` | web, macOS | refused, a hard error (`FileBodyNotOnDvui`) [source: RECIPES 1163] | S-M; later |
| Pointer events, capture, lock, gestures | every target | yes [source: GUIDE 832-850] | none |
| Plugins (`Build.roc`) | every boink build | target-neutral in boink; no DVUI test [inferred] | test only (DV9) |
| Language server | every schema | DVUI completion and diagnostics [source: GUIDE 36] | variant files (DV5) |

### 2.5 Release, checks, specs, sizes

| Feature | Others | DVUI today | Gap |
|---|---|---|---|
| Release bundle | each platform | `roc-boink-dvui-platform` and `roc-boink-dvui`, x64 Linux (glibc) only [source] | OS ports: Q3 |
| `boink new --platform=dvui` | prints `boink dev app.roc` (web, Blitz) | prints `boink build app.roc` [measured] | DV2, S |
| Check build and the render law | web `boink build --check`, Blitz `--boink-check` | `--boink-check` on the host (the law after each turn), `expect law` [source: docs/dvui/TESTING.md 325, 439]; `boink build --headless` | none |
| Specs | `.scm` on TestHost, web, Blitz, DVUI, macOS | `spec-dvui` (engine only), `spec-dvui-walk` (testing backend) [source] | nav steps (DV3) |
| Sizes | web wasm and Blitz executables gated (`perf/sizes.tsv`, `tests/blitz/release-sizes.txt`) | one row, `dvui/headless/libhost.a`, not gated; no app size [source: `perf/sizes.tsv`] | DV10, S |
| Docs | GUIDE, RECIPES, tutorial (web, desktop = Blitz) | `docs/dvui/` (7 files), RECIPES 6; no tutorial | not in 0.0.8 (tutorial) |

### 2.6 Dev mode

| Feature | Blitz | macOS | DVUI today | Gap |
|---|---|---|---|---|
| Level 1: build, watch, restart | yes | yes | yes [measured: dev-dvui] | none |
| Level 2: markup swap with no build | yes | yes | yes [measured] | none |
| Level 3: model kept over a build | yes | yes | yes [measured] | none |
| `boink dev` from the release bundle | yes (`blitz_dev_url_test.sh`) | yes | yes (`tests/release/dvui_dev_url_test.sh`, in the release check) [source] | none |
| Error overlay over the window | yes (`dev-error`, `set_overlay`) [source: `devimpl.rs:8-31`] | yes (`engine/dev.zig:23`, `dev-error`) [source] | no: the report goes to boink's terminal only [source: `platforms/dvui/host/dev.zig:23`] | DV8, M |
| "Model not kept" notice in the window | yes | as overlay text | terminal line only | DV8 |
| Window place over a rebuild | n/a (Blitz) | yes (`window main X Y W H`, `boink_engine_dev_place`) [source] | no ("SDL places a new window") [source] | DV8, S |
| Windows: the quit file `dev-state.quit` | yes | n/a | n/a: DVUI does not run on Windows. The host's stop is SIGTERM (`std.os.linux`) [source] | with a Windows port only (Q3) |
| `--routes` app in dev mode | yes | n/a | after DV3 [inferred] | DV3 test |

## 3. Verdicts for 0.0.8

Cost: S under a day of an agent, M one to three, L more. Headless tests only: no window. The three test tools are the engine-only host (`dvui-test-engine`, `dvui-tpl` scripts, `spec-dvui`), DVUI's testing backend (`-Ddvui`: `dvui-hello`, `dvui-test-walk`, `spec-dvui-walk`), and `scripts/dev-dvui.sh` (the headless dev host).

| Gap | 0.0.8 | Cost | Headless test |
|---|---|---|---|
| Freeze notes and docs that say frozen | yes (DV1) | S | `python3 -I scripts/cookbook-files.py`, doc links; a grep for "frozen" in the files of 1.1 |
| `boink new` says `boink dev`; `--routes` for DVUI | yes (DV2) | S | `boink` unit test of new.zig; `tests/release/boink_new_smoke.sh` line; `dvui-tpl` builds the routed template |
| Router on DVUI: port `boink.nav`, history, Back and Forward gestures, start URL | yes (DV3) | M | `examples/dvui/routes` with a `dvui-tpl` script; `routes.scm` on `spec-dvui` (navigate, back, forward, `expect-current-location`, `expect-document-title`); nav.zig unit tests already run |
| `<boink:leave>` on DVUI, the close dialog | yes (DV4) | M | a spec: a held push, `proceed`, `stay`; the dialog on the walk (`spec-dvui-walk`, a `close` host step) |
| File variant `dvui` | yes (DV5) | S | `routes_variants_dvui` golden; `boink-lsp` test of a variant file |
| `media`: color scheme and reduced motion; OS reduced motion | yes (DV6) | S | `target_dvui_media` golden; a script with `scheme dark` and `motion reduce` steps (they exist) |
| `<boink:frame>` and `core.Timeline` | yes (DV7), after K4 is merged | M | `timeline.scm` on `spec-dvui` with `advance`; idle check: no frame when no frame sub is mounted |
| Dev overlay, notice, window place | yes (DV8) | M | `scripts/dev-dvui.sh` new steps: a type error gives `[host] dev: error shown`, the fix clears it, `window main` in the state; the overlay drawn on the testing backend (`dvui-test-walk` case) |
| Key subscription in templates | yes (DV9) | S | `target_dvui_keys` golden and a script with `key` steps |
| Plugins on DVUI, `select=` | yes (DV9, tests only) | S | a DVUI app with a `Build.roc` plugin in `dvui-tpl`; a `select=` golden |
| Sizes recorded | yes (DV10) | S | `scripts/perf-record.sh sizes --hosts` rows: window and headless libhost.a, counter and todos executables |
| User docs | yes (DV11) | S | checklist |
| Production `ops` lowering (D7 reversal), and with it forms wiring and per-item edits | yes (user, Q2): section 7 | M | section 7.6 |
| `scale`, `Spring` on DVUI | no | L, M | - |
| `Http.open!` transfers, `file_body` | no | M, S-M | - |
| macOS, Windows, Linux arm64 ports (and the quit file) | yes (user, Q3): section 8 | S (arm64 Linux), M (macOS), L (Windows) | section 8.6 |
| Tutorial for DVUI | no | M | - |

## 4. Design notes for the rows

### 4.1 The router on DVUI (DV3)

| Part | Change |
|---|---|
| `platforms/dvui/main.roc` | In the effect switch (lines 240-245), kinds 6 (`port_send!` to `boink.nav`), 3 (`Router.load!`) and 9 (focus) go to a new hosted `Host.nav!(kind, text)`, as macOS does (`platforms/macos/main.roc:225-252`). Other ports stay dropped |
| Host | A new `platforms/dvui/host/nav.zig` glue: it imports `platforms/macos/engine/nav.zig` as a module (no copy, no move: NV12 and the Android staging read that path), calls `nav.command`, and after each turn takes `nav.take()` and fires each event on the mounted `port` subs whose arg is `boink.nav` (the same delivery as `widgets.zig` window subs) |
| Start | `nav.fromFlags(args)`: line 1 of the arguments is the URL when it starts with `/`, as on Blitz; else `/` |
| Gestures | Alt+Left, Alt+Right, mouse buttons 4 and 5: `nav.go(-1)` and `nav.go(1)` (Blitz's rule). The scroll of an entry: not in 0.0.8 [proposal] |
| Title | `<boink:title>` already sets the window title |
| `load` | `Router.load!` of an `http(s)` URL opens the system browser with `xdg-open` (DVUI has no open-URL call today) [proposal] |
| Spec driver | `specsteps.zig` reads `navigate`, `back`, `forward`, `initial-location`, `expect-current-location`; `packages/spec` `Step.dvui_runs` lists them |
| Size | nav.zig adds to the host; DV10 records it in `perf/feature-costs.tsv` |

### 4.2 Leave guards (DV4)

Remove the `refused_subs` entry of `leave` from `packages/dvui/boink.zon`; the host counts mounted `leave` subs by level (`nav.leaveChanged`), so a held navigation is `held\n...` on the port (nav.zig does it). Window close and quit: while a guard with `when` true is mounted, a `dvui.dialog` "Discard unsaved changes?" with Discard and Cancel, once per guarded window; a window with an `on_close` handler runs the handler instead (Blitz's rule, GUIDE 580). The golden `err_leave_dvui` becomes a positive golden `target_dvui_leave`. An L3 `View.leave` works too.

### 4.3 File variants (DV5)

`routes.zig` `variant_names` gets `dvui`; `variantsOf(dvui schema)` is `{dvui}` then the plain file. The `web` variant stays web and Blitz. The language server checks a `Page.dvui.boink` against the DVUI schema. Q1 asks about the name.

### 4.4 Dev mode (DV8)

boink already writes `dev-error` for the desktop hosts and clears it at a good build [source: `zig/boink/src/dev.zig:385, 701-706`]. The DVUI host's poll (`host/dev.zig`) reads it at each poll, as `platforms/macos/engine/dev.zig` does. A non-empty report: a floating DVUI window "Build failed" over the main window with the report text (no colours) and its first error line; an empty file closes it. "Model not kept: REASON" shows as one line in the same window for 5 s. Window place: at save, the state file gets `window main X Y W H` (SDL_GetWindowPosition and Size); at start, the host places the main window from it. On Wayland SDL gives no position: size only. The headless host logs `[host] dev: error shown (N lines)`, `error cleared`, `place X Y W H` so `dev-dvui.sh` checks them.

## 5. Rows

Order: DV1 first (docs only), then DV2, DV5, DV6, DV9 (small, independent), then DV3, DV4 (the router chain), DV7 (after K4), DV8, then DV10, DV11 last. Each row: commit in its own worktree on a branch from `next-008`, gate the steps named, mutants where a test is added.

| Row | What | Files | Steps (gate) | Depends on | Size | Model |
|---|---|---|---|---|---|---|
| DV1 | Unfreeze: each note of 1.1 says DVUI is a full target; `DVUI-FROZEN.md` gets a status line that names this design and stays a record; TEMPLATE_TARGETS gets D8 (2026-12-22, supersedes D2's scope); the wrong "reduced motion: yes" cell of GUIDE becomes "no" until DV6 | the files of 1.1 (not the history rows) | `python3 -I scripts/cookbook-files.py`, link check of the touched docs | - | S | Haiku |
| DV2 | `boink new --platform=dvui` prints `boink dev app.roc`; `--routes` makes a routed DVUI app from a new `templates/new/dvui-routes` (after DV3); the release check's `boink new` smoke | `zig/boink/src/new.zig`, `templates/new/dvui-routes/`, `scripts/release-*.sh` stage of templates, `tests/release/boink_new_smoke.sh` | `boink` unit tests, `boink-test`, `dvui-tpl` | DV3 for `--routes` (the message part goes first) | S | Sonnet |
| DV3 | The router on DVUI (4.1) | `platforms/dvui/{main.roc,Host.roc}`, `platforms/dvui/host/{nav.zig (new),hosted.zig,loop.zig,script.zig,specsteps.zig,widgets.zig}`, `packages/spec/Step.roc`, `build.zig` (module import, `dvui-tpl` list), `examples/dvui/routes/` (new), `examples/dvui/routes/specs/` | `dvui-test-engine`, `dvui-tpl`, `spec-dvui-1..3`, `spec-dvui-mutants`, `dvui-check`, `test-roc` (Step.roc); mutant: gestures do nothing, events not fired | - | M | Opus (medium) |
| DV4 | Leave guards and the close dialog (4.2) | `packages/dvui/boink.zon`, `platforms/dvui/host/{nav.zig,windows.zig,loop.zig}`, `tests/boink/err_leave_dvui` to `target_dvui_leave`, a spec | `boink-test`, `dvui-tpl`, `spec-dvui-*`, `spec-dvui-walk` | DV3 | M | Sonnet |
| DV5 | Variant `dvui` (4.3) | `zig/boink/src/routes.zig`, `lsp_analyze.zig` if it names the list, `tests/boink/routes_variants_dvui/` | `boink` unit tests, `boink-test`, `boink-lsp-test-1..3` | - | S | Sonnet |
| DV6 | `media` on DVUI: `prefers-color-scheme` and `prefers-reduced-motion` (`<boink:window event="scheme">` stays); OS reduced motion read once at start and on focus from GNOME's `enable-animations` (a `gsettings` call, off with `BOINK_REDUCED_MOTION`) | `packages/dvui/{boink.zon,Dvui.roc}`, `platforms/dvui/host/{widgets.zig,widgets3.zig,windows.zig}`, a golden, a script | `boink-test`, `dvui-tpl`, `dvui-test-engine`, `dvui-check` | - | S | Sonnet |
| DV7 | `<boink:frame>` on DVUI: each frame while mounted, the time in ms; the window idles with none; `core.Timeline` runs on it; KEYFRAMES 3 row DVUI updated | `packages/dvui/boink.zon`, `platforms/dvui/host/{loop.zig,tasks.zig,script.zig}`, `tests/parity/specs/timeline.scm` dvui verdict | `spec-dvui-*`, `dvui-tpl`, `dvui-test-engine`; mutant: a frame sub that never fires | K4 merged into next-008 | M | Sonnet |
| DV8 | Dev overlay, notice and window place (4.4) | `platforms/dvui/host/{dev.zig,loop.zig,windows.zig}`, `scripts/dev-dvui.sh` | `dvui-tpl` (runs dev-dvui), `dvui-test-walk` (-Ddvui, the overlay drawn); mutants: no read of `dev-error`, no place written | after MD3 is merged (both near `zig/boink/src/dev.zig`; DV8 should not need to change it) | M | Sonnet |
| DV9 | Key subscription in templates (`<boink:key event="keydown">`, `<boink:key event="shortcut" keys=...>` from the L3 `Sub("key", ...)`); tests of `select=` and of a plugin on DVUI | `packages/dvui/boink.zon`, goldens, `examples/dvui/` plugin app, `build.zig` lists | `boink-test`, `dvui-tpl`, `plugin-e2e` | - | S | Sonnet |
| DV10 | Sizes: record the window and headless `libhost.a` and the counter and todos executables (stripped) in `perf/sizes.tsv`; `perf/feature-costs.tsv` rows for nav (DV3) and frame (DV7). Records only, no budget unless the user gives one | `scripts/perf-record.sh`, `perf/*.tsv` | `sizes` | DV3, DV7 | S | Haiku |
| DV11 | User docs: GUIDE (routing on DVUI, leave, variant table, the word table, `media`, `frame`, the dev table), `docs/dvui/` (TEMPLATES, README, a "routes" section), RECIPES 6 (`boink dev`, routes), DEVELOPING 12.1 rows, TEMPLATES_DESIGN 12.1 "Differences from Blitz", CHANGELOG | docs, CHANGELOG | checklist, `python3 -I scripts/cookbook-files.py` | all | S | Haiku |
| DV12 | Milestone gate of the DVUI set: every `dvui-*` and `spec-dvui-*` step, `release-dvui` (bundle, check, mutants), `dev-dvui` | - | as named | all | S | Sonnet |

### 5.1 Conflicts with the other 0.0.8 rows

| Shared file | Other rows | Rule |
|---|---|---|
| `platforms/macos/engine/nav.zig` | NV10, NV11 (merged), NV12 (iOS), MI2 (iOS engine) | DV3 imports it and does not edit it. If DV3 needs a change there, it is a separate commit and the manager orders it after NV12 |
| `zig/boink/src/routes.zig` | NV9 (merged), NV10, NV11 (merged) | DV5 touches only `variant_names` and `variantsOf` |
| `zig/boink/src/new.zig`, `templates/new/` | MI6 (`boink new --platform=ios`) | DV2 after MI6, or a trivial merge (one line each) |
| `zig/boink/src/dev.zig`, `devremote.zig` | MD3, MI4 | DV8 needs no boink change [source: 4.4]; if it does, after MD3 and MI4 |
| `packages/dvui/boink.zon` | DV4, DV6, DV7, DV9 | serial in that order, or each rebases (separate entries) |
| `platforms/dvui/host/tween.zig`, `Tween.roc` | K6 (merged) | no DV row changes them |
| `build.zig` (`dvui-tpl` list, module of nav.zig) | MD5, MI2, MI4 (other sections) | append only |
| `docs/GUIDE.md`, `CHANGELOG.md` | MD7, MI7, SR9, NV docs | DV11 last; each row puts its CHANGELOG lines under Unreleased |
| `perf/sizes.tsv` | SR8 (merged), any size row | DV10 re-records after the others |
| `core.Timeline` | K4 (not merged into next-008 at 2bdc2cc3) | DV7 waits for it |

## 6. Questions for the user

| # | Question | Recommendation |
|---|---|---|
| Q1 | The file variant name for DVUI pages: `Page.dvui.boink`? | Yes, `dvui`. A neutral `desktop` would be wrong: Blitz is a desktop target and takes `web` |
| Q2 | Move the DVUI release build from the view lowering to the op list (`ops`), as web, Blitz and macOS? It gives boink's forms wiring and per-item edits on DVUI, and one lowering for dev and release | Not in 0.0.8: L, it touches every DVUI golden and the host's draw path. The dev build already uses `ops`, so dev mode is not affected. Plan it for the next milestone. Decided 2026-12-22: yes, in 0.0.8 (section 7) |
| Q3 | DVUI on other systems (macOS arm64, Windows x64, Linux arm64), with the Windows quit file for `boink dev`? | Not in 0.0.8: L each (fibers on Windows, a macOS SDK link, SDL3 cross builds, CI jobs). 0.0.8 stays Linux x64. Decided 2026-12-22: yes, in 0.0.8 (section 8) |
| Q4 | The README note "For a new desktop app, use Blitz": what should it say now? | Replace it with one line: Blitz for HTML and CSS apps, DVUI for a GPU UI with native widgets, both with the same features |

## 7. The op list for release builds (row DV0B, decision Q2)

Decision of the user, 2026-12-22: a DVUI release build draws from the op list (`ops`), as the dev build does and as web, Blitz and macOS do. One lowering for dev and release. This reverses D7 for DVUI (TEMPLATE_TARGETS).

### 7.1 What changes

| Part | Today | Change |
|---|---|---|
| `packages/dvui/boink.zon` | `.lowering = .view` [source: schema test 1730] | Remove the line: the default is `ops` |
| `zig/boink/src/schema.zig` 1025-1033 | `dvui_dev` is `dvui` with `lowering = .ops` | `dvui_dev` stays as a name (`--target=dvui-dev`) and is equal to `dvui`; the test "the lowering (DL): dvui lowers its view" changes to `ops` |
| `zig/boink/src/main.zig` 811-827, 1366-1367, 2020-2022 | Only a dev copy gets `ops: Foo.ops` (from the line `view = Foo.view`, `viewModule`) | Every DVUI build (build, run, test, `--headless`, dev) adds `ops: Foo.ops` to the copy's `App.{ ... }` when the literal has no `ops` and app.roc has `view = Foo.view`. A dev copy also gets `dev: {}` and `keep`, as today |
| `zig/boink/src/gen.zig` 12196-12200 (`viewLowering`) | used by DVUI only | No shipped schema uses it after the change. It stays in 0.0.8 (the schema unit test with `.lowering = .view` keeps it compiled and tested); its removal is a later cleanup |
| `platforms/dvui/main.roc` 102-111 (`view_for_host`) | `main.?ops` is read only when `main.?dev` is present | Read `main.?ops` in every build; without `ops` (an L3 app) the view is lowered at run time, as on Blitz (`platforms/blitz/main.roc` 130-132). The header comment (lines 1-8) changes |
| Host (`platforms/dvui/host/`) | draws a `Template(Model)` from `roc_view` | No change: the dev build already sends the op list through the same `roc_view` [measured: 7.3, a release-flavor archive linked with the headless host passes the scripts] |
| Examples and template | `main = App.{ init!, view }` in `examples/dvui/{counter,todos,fade,lazy,search,rows,swap,cards,index}/app.roc`, `templates/new/dvui/app.roc` | Name `ops` as Blitz and macOS apps do (`main = App.{ init!, view, ops }`, `ops = Counter.ops`). boink's own injection (row above) keeps older apps working |
| `tests/boink/target_dvui*` (19 goldens) | generated modules with view labels, no `ops`; their app.roc files are built by plain `roc` in `dvui-tpl` | Regenerated (`ops` and the read and write sets); each app.roc names `ops` |
| Scripts with `expect calls` | counts of the view lowering | New counts: the op list calls fewer holes [measured: 9 of the 19 `expect calls` of `todos.txt` drop by 1] |
| Forms wiring | not on DVUI: a template calls `F.touch` and `F.edit` (GUIDE 467) | `.form` in `packages/dvui/boink.zon` (as `packages/macos/boink.zon` 266-290): `blur` (a new host event: the text field loses the focus), `invalid` (a new prop: the error border, and the invalid flag for screen readers where AccessKit has one) [proposal], focus `[invalid]` (the focus effect of a `<form>`; the host's selector match of `ctx.scroll_to!` finds the node) [proposal], choices `checkbox`, `radio_group`, `slider` (the DVUI tags with a `bind:`), the `maxlength` constraint on `text_input`. Row DV15 |
| Edit statements (`map`) | DVUI reconciles the list in full (GUIDE 1326) | The engine refreshes the named items, as on the other targets (the op list has the field table). Docs change; the `swap` and `index` scripts test it |

### 7.2 What the view lowering did that `ops` must also do

| Duty of the release path | With `ops` |
|---|---|
| Draw the template, refresh after a write | The engine (`hostlib/engine`) from the op list, as in dev [measured: dev-dvui (DV0), 7.3] |
| `{#await}` parts and their settle | `Template.settled_await_checked` in the `ops` branch (already in `view_for_host`) |
| The render law (`--boink-check`, `expect law`) | `render_for_host` keeps `View.render_in(app_view, ...)`: boink still writes `view` beside `ops` [measured: "law after each" in 7.3] |
| Label scopes for writes in components and items | The op list carries labels and sets (TEMPLATE_TARGETS D7 note) |
| Animation (`dvui.Tween`), `play:` | Same engine hooks in both paths [inferred: dev builds of `examples/dvui/fade` run in `dvui-test-walk` at dev] (DV13 gate runs `fade` in release) |
| `--headless` builds, `boink build --check` | Same copy edit (7.1); tested by `dvui-tpl` and the release check |
| An L3 app (no `.boink`) | Unchanged: no `ops`, run-time lowering |

### 7.3 Size effect [measured]

Probe: `boink build --target=x64glibc --opt=speed` of `examples/dvui/counter` and `todos` (A, the release lowering today), against a copy whose `App.{ ... }` names `ops`, built with `--target=dvui-dev` on a platform whose `view_for_host` reads `ops` in every build (B, the proposed release). Each archive linked with the headless host (`zig build dvui-dev-host`, `zig cc`), then `strip`. The probe edits were reverted.

| App | Archive A | Archive B | Delta | Stripped executable A | B | Delta | `--boink-test` of its script |
|---|---|---|---|---|---|---|---|
| counter | 195,588 B | 168,652 B | -26,936 B (-13.8 %) | 3,034,624 B | 3,017,648 B | -16,976 B (-0.6 %) | A pass, B pass |
| todos | 345,176 B | 318,184 B | -26,992 B (-7.8 %) | 3,143,424 B | 3,126,416 B | -17,008 B (-0.5 %) | A pass; B fails only `expect calls` (9 of 19 lines: 4 to 3, 2 to 1); with the `expect calls` lines left out, B passes all 19 events with the law after each |

The text of the counter archive goes from 115,859 B to 99,547 B. The release build gets smaller because a template app no longer carries the run-time lowering (`Template.lower_await_checked`). The host does not change. An L3 app does not change.

### 7.4 How release equals dev is proven

| Proof | Step |
|---|---|
| One generated module: `boink emit --target=dvui` and `--target=dvui-dev` give the same bytes for every `tests/boink/target_dvui*` and `examples/dvui/*` template | a `boink` unit test over the DVUI goldens (DV13) |
| One draw branch: `view_for_host` has no `main.?dev` around `ops` | `dvui-check` (the platform's `roc check`) and a `grep` line in `tests/dvui/check.sh` |
| The specs on both drivers build template apps with boink | DV14: `scripts/spec-driver.sh` builds a DVUI app whose directory has `.boink` files with `boink build` (today only the Blitz runner does, lines 152-176; the DVUI runners call plain `roc`), so `examples/dvui/*/specs/*.scm` run on `spec-dvui` (engine) and `spec-dvui-walk` (testing backend) at `--opt=speed` and `dev` |
| Before and after | DV14 records the verdict lines of the template specs and the `dvui-tpl` scripts before DV13 (view lowering); after DV13 they are equal except the `expect calls` lines, which the DV13 report lists one by one |
| Dev mode | `scripts/dev-dvui.sh` (24 checks) and `tests/release/dvui_dev_url_test.sh` unchanged and green |
| The release bundle | `scripts/release-dvui.sh check` builds a `.boink` app with `boink build` from the URL and runs it |

### 7.5 Migration and risks

| Item | Note |
|---|---|
| Apps of users | No change needed: boink adds `ops` when app.roc has `view = Foo.view`. An app that names `ops` itself is the form that GUIDE and `boink new` show |
| boink 0.0.8 with an older DVUI bundle | The old platform reads `ops` only in dev: a release build lowers the view, which now has no labels (every hole reads all). Correct, slower. RELEASING notes that boink and the bundles come from one release |
| Risk: `expect calls` churn | Scripts and spec goldens change counts; a wrong count can hide a regression. Rule: each changed count goes down or stays; a count that goes up is a finding |
| Risk: a feature that only the view path had | None found in 7.2. The 19 goldens and the `dvui-tpl` scripts are the check |
| Risk: conflicts | DV4, DV6, DV7, DV9 change `packages/dvui/boink.zon` and goldens too: DV13 goes before them (9.1) |
| Docs | GUIDE (Forms table, edit statements, BUILD_FLAVORS 1.3, TEMPLATE_TARGETS D7 note and a D9 row, docs/dvui/TEMPLATES.md "lowers `view`"), CHANGELOG (Changed: DVUI release builds draw from the op list; New: forms wiring on DVUI) |

### 7.6 Rows (ops)

| Row | What | Files | Steps (gate) | Depends on | Size | Model |
|---|---|---|---|---|---|---|
| DV13 | `ops` for every DVUI build (7.1 without forms): schema, boink copy edit, `view_for_host`, examples and template name `ops`, 19 goldens, `expect calls`, the emit-equality unit test | `packages/dvui/boink.zon`, `zig/boink/src/{schema,main}.zig`, `platforms/dvui/main.roc`, `examples/dvui/*/app.roc`, `templates/new/dvui/app.roc`, `tests/boink/target_dvui*`, `examples/dvui/*/*.txt`, `tests/dvui/check.sh` | `boink` unit tests, `boink-test`, `dvui-tpl`, `dvui-check`, `dvui-test-engine`, `spec-dvui-1..3`, `spec-dvui-walk -Ddvui`, `dvui-dev-host` + `dev-dvui`, `release-dvui` check; mutants: `view_for_host` reads `ops` only in dev (killed by `expect calls`), boink adds no `ops` (killed by the unit test) | DV14 baseline recorded | M | Sonnet |
| DV14 | Spec driver: the DVUI runners build `.boink` app directories with boink; record the template verdicts before DV13; `examples/dvui/counter/specs/counter.scm` and `todos` specs from their scripts (`scripts/spec-from-txt.py dvui`) | `scripts/spec-driver.sh`, `examples/dvui/*/specs/` | `spec-dvui-1..3`, `spec-dvui-mutants`, `spec-dvui-walk -Ddvui` | - | S | Sonnet |
| DV15 | Forms wiring on DVUI (7.1 last rows): `.form`, host `blur` event, `invalid` prop, focus effect, `maxlength`; `examples/dvui/form` (the form of `examples/macos/form`) with a spec; GUIDE Forms row | `packages/dvui/boink.zon`, `platforms/dvui/host/{widgets,widgets3,props,tree}.zig`, `examples/dvui/form/`, a golden `target_dvui_forms` | `boink-test`, `dvui-tpl`, `spec-dvui-*`, `spec-dvui-walk`; mutants: no `blur` sent, `invalid` not drawn (walk rect or AX check) | DV13 | M | Opus (medium) |

## 8. Ports: macOS arm64, Windows x64, Linux arm64 (row DV0B, decision Q3)

Decision of the user, 2026-12-22: DVUI runs on macOS (arm64), Windows (x64) and Linux arm64 in 0.0.8, besides Linux x64.

### 8.1 Probes on this machine (Linux x64, Zig 0.17.0, Roc nightly-2026-12-16)

Method: a temporary build option for the target of `addDvui` (today fixed at `x86_64-linux-gnu`, `build.zig` 1748), then `zig build dvui-release [-Ddvui] -Dprobe-target=T`. Reverted after the probes. DVUI and SDL3 came from the Zig package cache (no download).

| Target | Headless host (`main.zig`, no SDL) | SDL3 (`libSDL3.a`) | Window host (`main_dvui.zig`) | Roc link of an app |
|---|---|---|---|---|
| aarch64-linux-gnu | exit 0, `libhost.a` 3.6 MB | exit 0, 31.7 MB (not stripped) | 1 error: `decor.zig:165` "@ptrCast increases pointer alignment" (the 7 `dlsym` casts of the Wayland decoration code need `@alignCast` on aarch64). With that fix: exit 0, 8.6 MB. AccessKit: no prebuilt library for linux arm64 in DVUI's AccessKit package (it has linux x86 and x86_64 only), so `-Daccesskit=false` | `roc build --target=arm64glibc` of `examples/dvui/counter_l3` on a probe platform (`crt1.o` and glibc 2.31 stubs from `zig cc -target aarch64-linux-gnu.2.31`, the window `libhost.a` and `libSDL3.a`): exit 0, an aarch64 PIE ELF, 22 MB with debug info. Not run (no aarch64 machine or emulator here) |
| x86_64-windows-gnu | 6 errors in the first pass (Zig stops there): `fiber.zig:28` (its own compile error: "Windows later: CreateFiber/SwitchToFiber"), `fiber.zig` 72 and 95, `ws.zig:584` (a socket is a `HANDLE`, not an `i32`), `std.process.Args` ("use initAllocator"), `std.os.linux` vDSO from a `clock_gettime` | exit 0, 23.2 MB | same errors as headless | not tried (no host) |
| aarch64-macos | 1 error in the first pass: `std.os.linux` (`clock_gettime` from `applog.zig:146` through `tasks.zig:533`) | fails: `unable to find system framework "Cocoa"`. SDL3 for macOS needs the macOS SDK; it cannot be built on Linux without one | stops at the headless error and SDL3 | not tried |

How much is Linux-only [source: `grep linux\.` in `platforms/dvui/host/*.zig`]: about 600 uses of `std.os.linux` in 20 files. The largest: `jobs.zig` (files, child processes, `xdg-open`, `notify-send`: 145), `guard.zig` (signals, `sigaltstack`, `mprotect`, ucontext: 65), `watch.zig` (inotify, with a polling fallback: 48), `tasks.zig` (40), `runner.zig`, `ws.zig`, `stdio.zig`, `dev.zig` (SIGTERM, `pread`), `applog.zig`, `completion.zig` (`eventfd`, futex). The portable parts: the engine, the tree, layout, CSS, tween, clipboard and file choosers (SDL3, `oshooks_sdl.zig`), TLS (own record layer; `std.crypto.Certificate.Bundle.rescan` reads the system store on macOS and Windows too), fibers on aarch64 macOS (the T4f probe of `.github/workflows/macos.yml` 975-992 runs `fiber.zig` on a Mac).

### 8.2 Per OS

| | Linux arm64 | Windows x64 | macOS arm64 |
|---|---|---|---|
| DVUI backend | SDL3 (as Linux x64) | SDL3 (one backend for all; DVUI's `dx11` backend would need its own window code in the host) | SDL3 (Metal renderer through SDL) |
| Host build | cross from Linux: works [measured] | cross from Linux after the port (SDL3 already cross-builds [measured]) | on the Mac runner (SDL3 needs the SDK frameworks [measured]); the Zig part also cross-builds from Linux after the port, for a compile check here |
| OS layer work | none but the `@alignCast` fix | L: fibers (Windows x64 switch with xmm6-15 and the TIB stack fields, or `CreateFiber`), the guard (guard page and a vectored exception handler), child processes (`CreateProcessW`), files, wake of the UI thread (an event), file watch (`ReadDirectoryChangesW`; the polling fallback first), Winsock in `ws.zig` and `http.zig`, stdin and stdout, paths (`%LOCALAPPDATA%` for logs and storage), open URL (`SDL_OpenURL`), notify (an error answer), args (`std.process.Args.initAllocator`) | M: POSIX in place of raw Linux calls (`poll`, a pipe for `eventfd`, `std.Thread.Futex`, `sigaction` with the Darwin ucontext that `guard.zig` already has for the fiber probe, `fstatat` for `statx`, directory reads, `pthread_kill` for `tgkill`, `posix_spawn` for `fork`), file watch (polling fallback first, kqueue later), paths (`~/Library/Application Support/<app>`, `~/Library/Logs/<app>`), `open` for `xdg-open` (or `SDL_OpenURL`), notify (`osascript`) |
| Roc target | `arm64glibc` | `x64mingw` (as Blitz: Zig's mingw-w64 runtime and the import libraries, `scripts/blitz.sh mingw_files`) | `arm64mac` (Roc's own libSystem stub; `.tbd` stubs for libobjc, libiconv and the frameworks SDL3 uses, made by `scripts/macos-stub-gen.py` from the undefined names of `libhost.a` and `libSDL3.a`, as the macOS platform bundle does) |
| AccessKit (screen readers) | no prebuilt library: off in 0.0.8 (Q-B2) | prebuilt `lib/windows/x86_64` | prebuilt `lib/macos/arm64` |
| OS reduced motion (DV6) | GSettings, as x64 | `SystemParametersInfo(SPI_GETCLIENTAREAANIMATION)` | `NSWorkspace.accessibilityDisplayShouldReduceMotion` through the Objective-C runtime |
| Window decorations (`decor.zig`) | as x64 (Wayland) | not compiled | not compiled |
| `boink dev` | as x64 (SIGTERM) | the host reads the quit file `dev-state.quit` (boink already writes it, `zig/boink/src/dev.zig` 729-741) in place of SIGTERM | SIGTERM (POSIX) |
| Console | - | Roc's x64mingw link makes a console-subsystem executable, so a console opens beside the window (the Blitz note, blitz-design.md 1379). 0.0.8: as Blitz (accepted there) | - |

### 8.3 The release bundle

`roc-boink-dvui-platform` stays one bundle, so that one app header builds on every OS (as `roc-boink-blitz`). Layout:

| Path | Contents |
|---|---|
| `main.roc` | the window platform; `targets` lists `x64glibc`, `arm64glibc`, `x64mingw`, `arm64mac`, each with its link inputs |
| `targets/x64glibc/` | as today |
| `targets/arm64glibc/` | window `libhost.a`, `libSDL3.a`, `crt1.o`, the glibc 2.31 stubs for aarch64 (no AccessKit, no libunwind) |
| `targets/x64mingw/` | window `libhost.a`, `libSDL3.a`, `libaccesskit.a`, the mingw-w64 runtime and import libraries (the Blitz set plus the system libraries SDL3 links, such as `winmm`, `imm32`, `version`, `setupapi`, `ole32`, `oleaut32`; DV19 takes the list from SDL3's link line) [inferred] |
| `targets/arm64mac/` | window `libhost.a`, `libSDL3.a`, `libaccesskit.a`, the generated `.tbd` stubs; built on the Mac |
| `headless/` | the headless platform with the same four targets (no SDL, no AccessKit) |
| licenses | as today, plus the mingw-w64 runtime texts and the stub header text of the macOS bundle; the license check (`release-dvui.sh`, line 189 "x64glibc" only) covers each target |

Assembly: the Mac part cannot be made on Linux and the bundle hash covers every target. So the macOS workflow job `release-bundle` also builds `targets/arm64mac/` (window and headless) and uploads them in the artifact `release-macos` as `dvui-arm64mac/`. The release on Linux (`scripts/release-dvui.sh build`) takes that directory (`DVUI_MAC_TARGETS=DIR`) and fails without it (a test run may pass `--no-mac`, which leaves `arm64mac` out of `main.roc`). RELEASING section 3 order changes: the Mac run comes first, then `release-platforms.sh VERSION`, then the comparison of the halves. This needs no Apple account and no signing: the macOS bundle already ships unsigned host libraries; a user's `roc build` links and ad-hoc signs on the Mac.

### 8.4 CI proof per OS

A new workflow `.github/workflows/dvui-targets.yml`, run by hand, modeled on `blitz-targets.yml` (job `release` on ubuntu-latest builds the release, or a `bundle_url` input takes a live one):

| Job | Runner | Checks |
|---|---|---|
| `arm64glibc` | `ubuntu-24.04-arm` | From the source: `zig build dvui-test-fiber dvui-test-sched dvui-test-engine spec-dvui` (engine only, no window). From the bundle (a fresh Roc cache, served on 127.0.0.1): `boink build --headless` of `examples/dvui/counter` and `todos` and `--boink-test` of their scripts; the window build of `counter_l3` links and `--boink-check` runs it under `xvfb-run` (an apt package on the runner); `tests/release/dvui_dev_url_test.sh` |
| `x64mingw` | `windows-latest` | The Roc nightly's Windows zip (as `blitz-targets.yml`); from the source: `dvui-test-fiber`, `dvui-test-sched`, `spec-dvui`; from the bundle: the same headless builds and scripts; the window counter opens, draws 2 frames and exits (`--smoke`); `dvui_dev_url_test.sh` in its Windows form (the quit file) |
| `arm64mac` | `macos-15` | The same three groups; the window smoke run in the runner's session; `otool -L` lists only `/usr/lib` and `/System/Library` (as `release-macos.sh check`) |

The spec runs per OS are the headless check: the engine spec driver and the testing backend need no display.

What this machine cannot prove: any run of an aarch64, Windows or macOS binary (no emulator, no Wine, no Mac); a macOS build of SDL3 or of the window host; screen readers; HiDPI on Retina and on Windows DPI scaling; file choosers on macOS and Windows; the Windows console. The manager runs the workflow on a test branch (`dvui-ci-*`, deleted after), as for the macOS and iOS checks.

### 8.5 Risks

| Risk | Note |
|---|---|
| Windows host port is the largest item of 0.0.8 DVUI | Split in two rows (DV18, DV19); the polling file watch and an error answer for notify keep the first cut small |
| Zig 0.17 `std.Io` on Windows | The host uses raw syscalls, not `std.Io`, for most work; the port goes through `std.posix` and `std.os.windows` |
| AccessKit off on Linux arm64 | Screen readers do not work there in 0.0.8; GUIDE says so |
| The bundle grows | SDL3 (about 23-32 MB per target before strip), AccessKit (44 MB before strip) per target. Strip and normalize as today; DV21 records the sizes |
| Two-machine release | The Mac artifact expires after 7 days; the release must run soon after the Mac run (as today for `roc-boink-macos`) |

### 8.6 Rows (ports)

| Row | What | Files | Steps (gate) | Depends on | Size | Model |
|---|---|---|---|---|---|---|
| DV16 | `-Ddvui-target` option of `addDvui`; Linux arm64: the `@alignCast` fix, `arm64glibc` in package-dvui (crt files per arch), AccessKit off for arm64, the release check links counter for arm64glibc | `build.zig`, `platforms/dvui/host/decor.zig`, `scripts/{package,release}-dvui.sh` | `dvui-release -Ddvui -Ddvui-target=aarch64-linux-gnu`, `release-dvui` (bundle and check), all `dvui-*` x64 steps unchanged | - | S | Sonnet |
| DV17 | OS layer, POSIX part: the host's Linux calls behind `platforms/dvui/host/os.zig` (Linux and Darwin), the macOS paths, open and notify; the headless and Zig window parts compile for aarch64-macos on Linux | `platforms/dvui/host/*.zig` (20 files) | every `dvui-*` and `spec-dvui-*` step on Linux; `dvui-release -Ddvui-target=aarch64-macos` (headless) exit 0 | DV16 | L | Opus (medium) |
| DV18 | Windows part 1: fibers, guard, scheduler on Windows x64; `dvui-test-fiber` and `dvui-test-sched` cross-compile here and run on `windows-latest` | `fiber.zig`, `guard.zig`, `sched.zig`, `os.zig` | `dvui-test-fiber`, `dvui-test-sched` (Linux); the workflow job (manager) | DV17 | M | Opus (medium) |
| DV19 | Windows part 2: processes, files, watch (polling), wake, Winsock, stdio, paths, args, the quit file in `dev.zig`; `x64mingw` target in package-dvui | `jobs.zig`, `watch.zig`, `completion.zig`, `ws.zig`, `http.zig`, `stdio.zig`, `dev.zig`, `applog.zig`, `tasks.zig`, `scripts/package-dvui.sh` | `dvui-release -Ddvui -Ddvui-target=x86_64-windows-gnu` exit 0; all Linux `dvui-*` steps | DV18 | L | Opus (medium) |
| DV20 | macOS window host on the Mac: SDL3 with the SDK frameworks, the stubs, `targets/arm64mac/` for window and headless, uploaded by `release-bundle` as `dvui-arm64mac/` | `scripts/release-dvui.sh` (a `mac-targets` mode), `.github/workflows/macos.yml` (`release-bundle`), `scripts/macos-stub-gen.py` if it needs SDL's names | the macOS workflow `release-bundle` (manager) | DV17 | M | Sonnet |
| DV21 | Bundle of four targets, licenses per target, RELEASING order, `dvui-targets.yml` and its jobs (8.4), sizes per target | `scripts/{release-dvui,package-dvui,release-platforms}.sh`, `.github/workflows/dvui-targets.yml`, `docs/RELEASING.md`, `perf/sizes.tsv` | `release-dvui` (bundle, check, mutants: a missing target file, a target without its license); the workflow (manager) | DV16, DV19, DV20 | M | Sonnet |

## 9. Row order for 0.0.8 (all DV rows)

### 9.1 Order

| Wave | Rows | Note |
|---|---|---|
| 1 | DV1 (merged), DV2 (message part), DV5, DV14, DV16 | independent; DV14 records the view-lowering baseline before DV13 |
| 2 | DV13 | before every other row that changes `packages/dvui/boink.zon` or DVUI goldens |
| 3 | DV3 (router), DV6, DV9, DV15, DV17 | DV3 and DV15 both touch `widgets.zig`: DV15 after DV3 if both are open at once. DV17 touches every host file: it rebases last of this wave |
| 4 | DV4 (after DV3), DV7 (after K4), DV18 | |
| 5 | DV8, DV19, DV20 | DV8 and DV19 both touch `platforms/dvui/host/dev.zig`: DV8 first |
| 6 | DV10 (sizes, now also per target), DV21 | |
| 7 | DV11 (docs, with 7.5 and 8 docs), DV12 (gate, with the workflow runs of 8.4) | last |

### 9.2 Conflicts with other 0.0.8 rows

| Shared file | Other rows | Rule |
|---|---|---|
| `.github/workflows/macos.yml` job `release-bundle` | MI6 (iOS release bundle on the same job) | DV20 after MI6; it appends steps after MI6's and adds `dvui-arm64mac/` to the artifact. The job's 20-minute limit may need a raise: DV20 measures it |
| `scripts/release.sh`, `scripts/release-platforms.sh` | MI6 (`manifest-ios.json`, `header-ios.roc`) | DV21 after MI6; DVUI changes stay in `release-dvui.sh` and its `dvui_check`; `release-platforms.sh` gets only the `DVUI_MAC_TARGETS` pass-through |
| `scripts/release-check-macos.sh` | MI6 | DV21 adds a check that `dvui-arm64mac/` is in the Mac artifact, after MI6 |
| `docs/RELEASING.md` | MI6, MI7 | DV21 changes the DVUI section and the order of section 3; MI7 the iOS rows |
| `zig/boink/src/main.zig` (`keepPlan`, the copy edit) | MD1 (`keepPlan` for android and ios), MI4 | DV13 after MD1 (merged or not, a small rebase) |
| `build.zig` `addDvui` | DV3, DV9 (lists), MD5, MI2, MI4 | DV16 changes only the `target` line and adds the option |
| `platforms/dvui/host/dev.zig` | DV8, DV19 | DV8 first |
| `platforms/dvui/main.roc` | DV3 (`Host.nav!`) | DV13 changes only `view_for_host` and the header: no overlap |
| `tests/boink/target_dvui*` goldens | DV4 (`err_leave_dvui`), DV6, DV9 | DV13 first |

## 10. Questions for the user (row DV0B)

| # | Question | Recommendation |
|---|---|---|
| Q-B1 | The macOS DVUI host can only be built on a Mac (SDL3 needs the SDK). The one DVUI bundle then needs the Mac job's `dvui-arm64mac/` before the Linux release bundles it, so the Mac workflow runs first at each release. Accept this order? | Yes. The other choice, a second bundle for macOS, makes an app header name a different URL per OS |
| Q-B2 | Linux arm64 has no prebuilt AccessKit library. Ship DVUI on Linux arm64 without screen reader support in 0.0.8? | Yes; build AccessKit from source for arm64 in a later milestone |
| Q-B3 | Windows executables of Roc's `x64mingw` link open a console beside the window (as Blitz on Windows). Accept for 0.0.8? | Yes, as Blitz; a `/subsystem:windows` link needs a Roc change |
| Q-B4 | The Windows host is the largest port (DV18, DV19: L). If it is not ready at the milestone gate, may 0.0.8 ship DVUI for Linux x64, Linux arm64 and macOS, with Windows in 0.0.9? | Yes: release the ports that pass their workflow job; the rows stay in order |

Nothing is needed from the user for signing: the bundle ships unsigned static libraries, as the macOS bundle does.
