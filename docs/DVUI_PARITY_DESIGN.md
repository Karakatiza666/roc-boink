# DVUI parity: design (0.0.8)

Status: design, 2026-12-22 (row DV0). Base: `next-008` at 2bdc2cc3. Decision of the user, 2026-12-22: 0.0.8 unfreezes the DVUI target and brings it to feature parity with the other targets (web, Blitz, macOS, Android, iOS), dev mode included. This document lists the gaps, recommends what goes into 0.0.8, and gives the rows DV1 to DV12.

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
| Production `ops` lowering (D7 reversal), and with it forms wiring and per-item edits | no (Q2) | L | - |
| `scale`, `Spring` on DVUI | no | L, M | - |
| `Http.open!` transfers, `file_body` | no | M, S-M | - |
| macOS, Windows, Linux arm64 ports (and the quit file) | no (Q3) | L each | - |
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
| Q2 | Move the DVUI release build from the view lowering to the op list (`ops`), as web, Blitz and macOS? It gives boink's forms wiring and per-item edits on DVUI, and one lowering for dev and release | Not in 0.0.8: L, it touches every DVUI golden and the host's draw path. The dev build already uses `ops`, so dev mode is not affected. Plan it for the next milestone |
| Q3 | DVUI on other systems (macOS arm64, Windows x64, Linux arm64), with the Windows quit file for `boink dev`? | Not in 0.0.8: L each (fibers on Windows, a macOS SDK link, SDL3 cross builds, CI jobs). 0.0.8 stays Linux x64 |
| Q4 | The README note "For a new desktop app, use Blitz": what should it say now? | Replace it with one line: Blitz for HTML and CSS apps, DVUI for a GPU UI with native widgets, both with the same features |
