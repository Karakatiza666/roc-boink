# Boink compared with other frameworks

Status: compilation, 2026-11-26, at `c5cce9d`. This file gathers every comparison of Boink with other frameworks that the docs record, and it is the home for future comparison results (section 15). It adds no new measurement. Since 2026-11-26 it also holds the full roc-signals comparison (section 2), which was `docs/BOINK_VS_ROC_SIGNALS.md`. Since 2026-11-30 the Joy section (5) is against 0.35.0, and section 13 compares with Kite.

Layout: multi-framework content is only in the summary tables of section 1. Each later section compares Boink with one framework.

Labels, as in the sources: [source] read at the path and line; [measured] counted or run by the source doc; [inferred] reasoning, not checked; [plan] depends on work that is not built; [model knowledge] from a model's training data, not checked against current sources. "RS" is roc-signals. A path with the prefix `joy:`, `joy-html:` or `kite:` is in that upstream repository, at the commit its section names. Other references are repository paths with line numbers.

Template handlers in this file use the explicit parameter of boink 0.15.0 (HP, user decision 2026-11-26): `onclick={|_| count = count + 1}`, `onkeydown={|e| if e == "Enter" {...}}`. The implicit name `event` is gone (`docs/TEMPLATES_DESIGN.md:216`, `docs/BOINK_CONSOLIDATE.md:250`).

## 1. Overview

Boink is the Shpadoinkle UI model in Roc. An app has one model. A view is a value built once, with holes that read the model. A handler is a pure `s -> s` continuation; there is no `Msg` type and no `update` function. Parts compose by lenses (`focus`, `each`). Apps are written as `.boink` templates (Svelte-like markup with Roc expressions), which the `boink` compiler (Zig) turns into Roc modules, or by hand with `Html` calls (L3). The reactivity model is precompiled hole tracking: `boink` and the lens types give each hole a static read set and each handler a static write set, and the engine calls again only the holes whose read set meets the write set. One engine in Zig serves all hosts: web (wasm and `runtime.js`), the Blitz desktop host (Stylo CSS, Taffy layout, Vello), DVUI (frozen) and macOS (in work). Sources: `README.md:10`, `README.md:173-241`, `docs/BOINK_SIGNALS.md:7-34`.

### 1.1 Summary: model

"n.c." means not compared. Rows marked "unverified" are from model knowledge, not verified, 2026-11-26 (a conversation of that day; nothing was read in a source or run); check them before a decision uses them.

| Framework | Language | Templates | Reactivity model | Update granularity | Section, or note against Boink |
|---|---|---|---|---|---|
| Boink | Roc; engine in Zig | `.boink` (Svelte-like, Roc expressions), or L3 `Html` calls | Precompiled hole tracking: static read and write sets | One hole, one keyed item | 1 |
| roc-signals `57a4137` | Roc | Markup literals checked at compile time; `Elem` builders | Signals and stores; a handler returns its writes | One hole, one row; bits modulo 64 past 64 cells | 2 |
| Svelte 3 and 4 | n.c. | Svelte syntax (Boink's template syntax comes from it) | Compile-time dirty bits, set when an assignment runs | The expressions of a component that read a dirty variable | 3 |
| Svelte 5 | n.c. | Svelte 5 syntax (runes, `{#await}`, transitions) | Signals | The signals written and their effects | 3 |
| Solid | n.c. | Template strings with `insert` and `effect` calls | Signals | One binding per signal | 4 |
| Leptos | n.c. | n.c. | Signals | One binding per signal | none |
| React | n.c. | JSX; Boink takes its white-space rule (`docs/TEMPLATES_DESIGN.md:612`) | Re-render and diff | A subtree, then a virtual DOM diff | none |
| Joy `0.35.0` (`feab8c2`) | Roc; Rust host | None: `view(model)` builds a tree | Elm-style `Model`, `Msg`, `update`; virtual DOM diff | The whole view (less the `lazy` regions that skip), then a diff | 5 |
| Elm | Elm | n.c. | Re-render and diff; `Msg` as data | A subtree, then a virtual DOM diff | 6 |
| Vue 3 | n.c. | n.c. | n.c. (compared for shared state only) | n.c. | 7 |
| ivi | n.c. | Compiled templates | Named with Svelte and Solid as the compiled-template family | n.c. | none |
| Shpadoinkle | Haskell | n.c. | Pure view, continuations, lenses; virtual DOM | A virtual DOM diff | 12 |
| roux `e147f21` with rocstache `ec1d555` | Roc | rocstache, bytecode beside the executable | n.c. | n.c. | 8 |
| Terrocotta `d497a06` | Roc | None | Elm MVU, immediate mode | Everything, every frame | 9 |
| roc-gui `1281c0f` | Roc; Rust host | None: `render : State -> Elem(State)` | Handlers return an `Action`; a component boundary re-renders; opt-in `memo` | The boundary's `render` | 10 |
| roc-native-macos `15f3a0e` | Roc and Swift | `ui-*` elements | The roc-signals engine | As roc-signals | 11 |
| Kite `05bd02e` | Roc; Rust host | None: `view(model, env)` builds a tree | One boxed model, handlers `model, Event -> model`, no `Msg`; the whole view runs again | Native: the whole view and layout. Web: the whole view, then a diff | 13 |
| Dioxus (Native), unverified | Rust | `rsx!` (JSX-like) | Virtual DOM diffing | n.c. | Nearest neighbour (same renderer); Rust ownership noise in UI code |
| Slint, unverified | `.slint` markup; logic in Rust, C++, JS or Python | `.slint` markup | Reactive property bindings, compiled | Fine-grained bindings | Closest in compiled reactivity and brevity; two languages, no CSS |
| Sciter, unverified | JS (QuickJS) | HTML, JSX-like "Reactor" | n.c. | n.c. | Web DX without a browser; still JS |
| Tauri, unverified | Any web framework (Svelte and others) with Rust | As the web framework | As the web framework | As the web framework | Svelte-in-Electron DX with small binaries; still a browser engine and JS |
| Qt Quick (QML), unverified | QML with JS; C++ | Declarative QML | Bindings | Fine-grained bindings | Mature and brief; not CSS |
| Compose Multiplatform, unverified | Kotlin, with a compiler plugin | None: functions | Recomposition | Fine-grained recomposition | Strong DX; JVM; no CSS or templates |
| Flutter, unverified | Dart | None: widget trees | n.c. | n.c. | Good hot reload; deep nesting; no CSS |
| GPUI, unverified | Rust | None: code-first | n.c. | n.c. | Fast, young, code-first; roc-gui runs on it (10) |
| Makepad, unverified | Rust | A DSL | n.c. | n.c. | none |
| Xilem, unverified | Rust | None: code-first | n.c. | n.c. | none |
| Electron, unverified | JS (any web framework) | As the web framework; with Svelte, no virtual DOM | As the web framework | As the web framework | none |

Observations, unverified: no other framework listed combines compiled templates, real CSS and a native renderer. Boink's label-derived write sets give an update precision that only Slint, QML and Compose approach.

### 1.2 Summary: delivery

| Framework | Styling | Renderer, runtime | Size | Testing | Maturity |
|---|---|---|---|---|---|
| Boink | CSS and Tailwind (web, Blitz) | Zig engine in the host; wasm plus `runtime.js`; Blitz desktop; DVUI (frozen); macOS (in work) | counter 69,011 B, `todomvc_tpl` 96,594 B wasm (`--opt=size`); `runtime.js` 22,847 B Brotli 11 (`perf/sizes.tsv`, `1ae000e`) | `TestHost`, render law, check host, `.scm` specs, e2e, allocation gates | No release tag, no outside users |
| roc-signals | n.c. | Engine in Roc in every app (about 15,400 lines); `runtime.mjs` | `runtime.mjs` 75,642 B Brotli 11; wasm not recorded | 616 `.scm` files, walks, soak, 21 fuzz targets, CI on 3 OSes | 0.7.0, 0.8.0-rc1, rc2; one downstream user |
| Svelte 4 | n.c. | Code per component, small runtime | n.c. | n.c. | n.c. |
| Svelte 5, Solid | n.c. | A shared runtime (`$.template`, `$.each`; `dom-expressions`) | n.c. | n.c. | n.c. |
| Joy | CSS | Rust host in wasm, `runtime.js`; web only | 27.5 KB Brotli for its keyed jfb page ([source], its README); the fork of 0.34: TodoMVC 86,814 B (`--opt=speed`, release) | 73 Node harness files, 40 browser test files ([measured], counted) | 0.35.0 (2026-11-24) |
| roux | n.c. | n.c. | n.c. | n.c. | Has an LSP and a tree-sitter grammar |
| Terrocotta | Typed style builder, seed themes | Clay layout, raylib (`roc-ray`) | n.c. | Committed allocation limits per benchmark | 0.3.0, 422 commits, CI on 3 OSes |
| roc-gui | Style fields per widget | GPUI | n.c. | Specs with work counters, a real-window runner | 0.1.0, about 700 commits |
| roc-native-macos | NSStackView, Auto Layout | AppKit, Swift host | n.c. | n.c. | Windowed list flat to 1,000,000 rows |
| Kite | Typed tokens (`St`), Tailwind-like; emitted as CSS classes on web | Clay layout port, wgpu, winit; DOM host in wasm; Android e-ink | `im-counter` 1.3 MB wasm ([source], a log of 2026-08-07) | 168 gate recipes, 1,821 Rust tests ([measured], counted, not run) | No tag; one author, 1,379 commits; public since 2026-11-23 |
| Dioxus (Native), unverified | CSS | Blitz (the renderer of Boink's desktop host) | n.c. | n.c. | n.c. |
| Slint, unverified | Own property language, not CSS | Compiled native, GPU or software | Fits embedded devices | n.c. | n.c. |
| Sciter, unverified | Real CSS with extensions | Own small engine | A few MB | n.c. | Closed-source core |
| Tauri, unverified | CSS | System webview (differs per OS) | Small binaries | n.c. | n.c. |
| Qt Quick (QML), unverified | QML properties | Native GPU | n.c. | n.c. | Mature; licence and C++ weight |
| Compose Multiplatform, unverified | Modifier chains | Skia, on the JVM | n.c. | n.c. | n.c. |
| Flutter, unverified | Widget properties | Own engine (Impeller, Skia); good hot reload | n.c. | n.c. | n.c. |
| GPUI, unverified | Tailwind-like method chains | GPU native | n.c. | n.c. | Young |
| Makepad, Xilem, unverified | A DSL (Makepad); n.c. (Xilem) | GPU native; Xilem uses Vello, as Blitz does | n.c. | n.c. | Young |
| Electron, unverified | CSS | Bundled Chromium and Node | 100 to 200 MB idle; start-up time; JS garbage collection | n.c. | n.c. |

### 1.3 Reactivity models

| Model | Examples | Who knows the dependencies | When | Unit of update |
|---|---|---|---|---|
| Signals | Solid, Svelte 5, Leptos | The runtime, from the reads of each signal | Run time | One binding per signal |
| Compile-time dirty bits | Svelte 3 and 4 | The compiler, from assignments | Compile time | The expressions of a component that read a dirty variable |
| Re-render and diff | Elm, React, Joy, Kite (web), Shpadoinkle (Haskell) | Nobody: a diff finds the changes | Run time | A subtree of components, then a virtual DOM diff |
| Re-run every frame (immediate mode) | Terrocotta; Kite (native), only on the frames it rebuilds | Nobody | Each frame | The whole view and layout |
| Signals with answered writes | roc-signals | Reads at mount; writes from the handler's answer | Mount and run time | One hole, one row |
| Precompiled hole tracking | Boink | The lens types and `boink` (read and write sets) | Compile time, and view build for lens scopes | One hole (cell), one keyed item |

Source: `README.md:199-204`, sections 2, 9 and 13. For views, precompiled hole tracking gives the same granularity as signals; it is not a general reactivity library: dependencies are static and there are no free-standing cells (`README.md:206-213`). The design is the compiled-template family (Svelte, Solid templates, ivi), made fit for one immutable model by writes in place (`docs/BOINK_SIGNALS.md:898`).

### 1.4 Styling and rendering: libraries for Boink's desktop host

These compare libraries for Boink's own host, not frameworks for app authors. Each was read or run in the named doc.

| Library | Result | Source |
|---|---|---|
| DVUI (SDL3) | Chosen 2026-11-19; immediate mode, the host keeps the retained tree. Frozen since 2026-11-21 | `docs/gpu/round1-libraries.md:22-30` |
| Gooey, Knots | Built and run; immediate mode; not chosen (Gooey: Wayland-only on Linux) | `docs/gpu/round1-libraries.md:7-30` |
| Capy | Retained, native widgets, Zig 0.14.1, no change since 2025-12 | `docs/gpu/round1-libraries.md:22` |
| Blitz parts (Stylo, Taffy, Vello) | Chosen for the desktop host that replaces DVUI; the same crates as Dioxus Native | `docs/gpu/STACK-OPTIONS.md:99-100`, `docs/gpu/blitz-design.md:173`, `:316` |
| GPUI | Stack D: no CSS, own SDF renderer, `TestAppContext`; crates.io release stale. Its renderer against DVUI's CPU tessellation: keep DVUI until measured | `docs/gpu/STACK-OPTIONS.md:101`, `docs/gpu/RENDERER-OPTIONS.md:1-25` |
| Slint | Stack E: owns the loop (a custom `Platform` can give it back); no CSS; Skia, FemtoVG; 1.19 (2026-11-16); GPL-3, royalty-free or commercial | `docs/gpu/STACK-OPTIONS.md:102` |
| RmlUi | RCSS dialect; Tailwind v4 output fails; flex, no grid | `docs/gpu/STACK-OPTIONS.md:103` |
| wry (as Tauri) or CEF | A full browser; the whole renderer replaced, an IPC bridge | `docs/gpu/STACK-OPTIONS.md:104` |
| GTK4, Qt QSS | Not a CSS layout engine: out | `docs/gpu/STACK-OPTIONS.md:105` |
| litehtml, Ultralight, Sciter, Servo | Out (weak flex, a CSS dialect, or a full engine) | `docs/gpu/STACK-OPTIONS.md:106` |
| Flutter's relayout boundary | The model for the layout dirty stop | `docs/gpu/round1-architecture.md:462` |

### 1.5 Animation practice

What was compared: documented practice, by reading (`docs/ANIMATION_DESIGN.md:43-49`). No other animation library (for example GSAP or Motion) is compared in the docs.

| Library or host | Practice | What Boink takes | Section |
|---|---|---|---|
| Svelte 5 | `transition:`, `in:`, `out:`, `animate:`; local by default; leaving elements kept until their transitions end; an interrupted outro reverses; `css(t, u)` sampled into keyframes | Most of it | 3 |
| Headless UI v2 | Phase attributes `data-closed`, `data-enter`, `data-leave`, `data-transition`; a parent waits for its children's transitions | `transition:css` sets these attributes, so Tailwind's `data-closed:` variants work (decision 1, `docs/ANIMATION_DESIGN.md:278`) | none |
| Radix with `tailwindcss-animate` | `data-state="open\|closed"` with keyframe classes; `Presence` keeps the node until `animationend` | The leaving block plays the same role | none |
| Tailwind v4 | `starting:` is `@starting-style`; `data-*` and `motion-safe:`/`motion-reduce:` variants | Tailwind's `transition-*`, `duration-*`, `ease-*`, `animate-*` work on web and desktop | none |
| Web Animations in Chromium 1248 | The browser host plays the CSS engine's keyframes | A3w parity, 2026-11-24: 66 checks against the Blitz host, 62 the same, no tolerance; 4 desktop deviations from Web Animations 1, queued as fixes (`docs/ANIMATION_DESIGN.md:285-351`) | none |
| roc-ray | A simulation clock apart from the monotonic one | One host clock, virtual in tests (`docs/ANIMATION_DESIGN.md:49`) | none |
| roux, rocstache | No animation | n.c. | 8 |

### 1.6 Animation in the other Roc UI projects

Read 2026-12-09 from the public sources (not run). Joy at `1beafbc` (2026-12-08), roc-signals at `cf37d9a` (2026-12-06), roc-native-macos at `1b4142f` (2026-11-25), roc-gui at `d9b2cbb` (2026-11-24). Joy's row is the public API only, in our words. [source]

| Project | What it has | Public API | Verdict | Worth borrowing as an idea |
|---|---|---|---|---|
| Joy (`github.com/niclas-ahden/joy`) | No animation. Timers and keyed list identity are the only building blocks, so motion is the app's own CSS plus classes or styles | `Time.after(ms, to_msg)` (an effect), `Time.every(ms, to_msg)` (a subscription), `Time.debounce(key, ms, to_msg)`, `Time.cancel(key)`; each message carries the Unix time in ms. `Html.keyed(key, node)` gives a list item an identity ([Time.roc](https://github.com/niclas-ahden/joy/blob/main/platform/Time.roc), [time.roc example](https://github.com/niclas-ahden/joy/blob/main/examples/time.roc), [keyed_list.roc](https://github.com/niclas-ahden/joy/blob/main/examples/keyed_list.roc)). No reduced-motion or transition API | Weaker: no enter, leave, reorder, tween or reduced-motion support | A timer lives exactly while the subscription list returns it, so a time-driven value cancels with its owner (the lifetime rule of the KT1 design) |
| roc-signals (`github.com/lukewilliamboswell/roc-signals`) | Web only. The browser's View Transitions API, marked per batch; exit animation by a `leaving` flag, a timer and a CSS class | `Engine.command(ViewTransition(types))` from `Engine.watch_changes(signal, ...)`; types merge in first-issue order; the mount batch is never marked; `Engine.timer(ms)`; mount option `viewTransitions: "off"\|"document"`. CSS names rows with `view-transition-name` ([effects-and-browser](https://github.com/lukewilliamboswell/roc-signals/blob/main/www/content/docs/effects-and-browser.md), [transitions.roc](https://github.com/lukewilliamboswell/roc-signals/blob/main/www/samples/transitions.roc)). Reduced motion is app CSS (`prefers-reduced-motion`) | Weaker: one document-wide transition at a time, and a later one replaces the earlier at its final state, so there is no reversal. Its specs are as good: `expect-transitions N`, `expect-transition N "name"`, `expect-metric-delta view_transitions 1` ([motion.scm](https://github.com/lukewilliamboswell/roc-signals/blob/main/examples/reading-list/specs/motion.scm)) | Transition types as a named set (`:active-view-transition-type()`); an opt-out for an embedded mount; a count of transitions per kind (Boink has `transition<Type>`) |
| roc-native-macos (`github.com/lukewilliamboswell/roc-native-macos`) | No animation system. An indeterminate `busy` bar, and shader or canvas drawing driven by `f.dt`, `f.time`, `f.frame`; animation, opacity and shadows are listed as "deliberately not styleable" ([ui.adoc](https://github.com/lukewilliamboswell/roc-native-macos/blob/main/docs/ui.adoc)) | `busy(Signal(Bool), props)`; per-frame values in the shader environment | Weaker: none of Boink's native kinds (NSTableView rows, `CATransition`) | Making shader motion a rate of `dt`, so it looks the same at 60 and 120 Hz (a rule for a Boink frame timeline) |
| roc-gui (`github.com/lukewilliamboswell/roc-gui`) | No animation API. The Animation Studio example plays a 120-frame keyframe timeline on a retained canvas with cancellable timers; the frame is a pure function of the keys and the frame number, linear between keys, undo and redo included ([README](https://github.com/lukewilliamboswell/roc-gui/blob/main/examples/animation-studio/README.md)). A reduced-motion signal at platform level | `Gui.Appearance.current!()` gives `{ scheme, motion : [Full, Reduced] }`; `Gui.Appearance.next_change!(known)` waits for a change inside a keyed `Gui.Action.task` ([platform-api](https://github.com/lukewilliamboswell/roc-gui/blob/main/docs/platform-api.adoc)) | Weaker for UI motion; its keyframe evaluation is the model for a pure timeline | The preference as a live subscription (a change while an app runs); a timeline as a pure function of keys and time |

Where Boink is ahead of all four: enter and leave blocks that revive on reversal, keyed FLIP, native macOS kinds (table row fade, slide and gap; `CATransition` swap), framework-level Reduce Motion, one engine record set (INTRO, LEAVE, REVIVE, FLIP) over four hosts, and virtual-clock specs. None of the four has a keyframe timeline in its platform API (roc-gui has one only as an example app).

## 2. roc-signals

Repository: `github.com/lukewilliamboswell/roc-signals` (same author as roc-gui and roc-native-macos). Two reviews compared it with Boink. This section is the second review in full, with the first one in 2.12. RS paths are in the RS repository at `57a4137`.

Status: report, 2026-11-26. Boink at `c4792ca`. roc-signals at `57a4137` (2026-11-25), 37 commits after `e23f5c6`, the base of the first review (2026-11-21).

"Boink after the plan" means these steps are done: K1 to K3 (`computed`, option O5), X0 to X3 (`effect`, task writers), H1 to H3 (read pages), E1, T7 to T17 (DVUI and macOS targets), and the open rows of the work queue (`docs/BOINK_WRITES.md` 13 to 29). Each row that needs them has [plan].

Corrections made while folding: the task form follows the user decisions of 2026-11-26 in `docs/BOINK_TASK_WRITES.md:814-821` (effects through `io : Io({})`, one `Writer(T)` per written place, `ctx.at(...)`, no `Io(T)` task form, no `writes=` on `<boink:effect>`); the earlier text had `Io(Model)` tasks and `writes=`. Template handlers have the explicit parameter of HP. Rows marked "(corrected)" changed for these reasons.

### 2.1 Summary

| Area | Boink after the plan | roc-signals latest | Ahead | Why |
|---|---|---|---|---|
| Update granularity | One hole, one keyed item. Static read sets, exact for any number of places (read pages) [plan: H3] | One hole, one row. Static read signatures of 2 words, bits modulo 64: over-approximate past 64 cells | Boink, at scale [plan] | Pages give 0 extra calls on 1,000 and 10,000 places (model); RS shares bits and prunes by `==` |
| Write precision (updated by V4, 2026-11-27) | Templates: run-time arm sets, built (V1 to V3, `4a21c8c`, `c347eb9`, `1fabf5a`; `docs/BOINK_RUN_WRITES.md` 14 to 17). Each arm of a handler (an `if` or `else` block, a `match` branch, a loop body) has a static write set; the act reports the arms that ran and the host wakes only their readers. A key that changes nothing wakes nothing [measured, check host, hole calls]: template TodoMVC key `a`, Enter (add), edit key `x`, Escape, Enter (commit), Enter (drop) 0/12/0/9/11/7 against its L3 twin 6/12/10/9/9/7; the calculator `examples/calc_tpl` (one `match` on the key) digit 2, operator 6, `=` 11, `=` by zero 2, Backspace 1, Escape 8, `m` 1, Shift 0, against 11/11/13/14/14/13/13/13 with the static set. L3 handlers keep static sets (opaque `s -> s`) | The write set is the handler's answer. A decision that returns `[]` wakes nothing | Equal for templates; RS for L3 and for equal values | Both now know what a template handler did. Boink counts a write of an equal value as a write (a digit always writes `fresh`, `docs/BOINK_RUN_WRITES.md` 13.4) and its L3 handlers stay opaque; RS prunes by `==` |
| Soundness of hand-written code (corrected) | Templates exact; task writers from `ctx.at(...)` need no promise [plan]. L3 labels (`Html.scope`, `.writes`) are promises, read by `boink check` (L1, L2 built) and checked on the check host | Lenses generated from the store description; write set from the answer. No promise | RS | Its types close the gap; Boink checks and tests it |
| Derived values | `computed` (O5): cached, cut off by `==`, no model field, readers wake on change. Engine part K1 built (`5eec6e2`); K2, K3 open | `derive`: a layer, pruned by `==` (built) | Equal on paper | Same rule; Boink's template form is one line |
| Effects and async (corrected) | Direct-style tasks: effects through `io : Io({})`, one `Writer(T)` per written place, each write with its own set [plan: X1, X2b]; keyed `<boink:effect>`, cancel with the block | Requests as data (`watch`, `resource`), reactions return writes; workers | Equal precision on paper; Boink for code shape | RS replies are exact; Boink's writers are exact by construction, and task code reads as plain code |
| Large sorted or filtered lists | Edit reports on a stored `List` (built); a filtered list pays a keys call | Keyed tables and table views in O(changes), windowed, counted | RS | Its tables are built and measured to 1,000,000 rows (roc-native-macos) |
| Local state | None: one model (a rule) | `Engine.state`, `remount_on` | RS | A Boink rule, not a gap in the code |
| Architecture | Engine in Zig in the host (3,384 lines), one for 4 hosts | Engine in Roc (about 15,400 lines) in every app; now also a package for other platforms | Boink for size and reuse; RS for one-language purity | 2.3 |
| Types the user sees | `View(Model)`, `Lens`, `Ctx`, `Io`, `Writer` | `Elem(ctx)`, `State(ctx, s)`, `Signal(ctx, a)`, `where [ctx.store : () -> Engine.Reach(ctx, _)]` | Boink | No context types, no `where` clauses |
| Writing an app | Template: 46 lines, about 9 concepts | 105 lines, about 13 concepts | Boink (templates) | 2.4 |
| Tooling | Templates with line-mapped errors, LSP, `boink explain`, dev mode with markup edits and a kept model | Compile-time checked markup literals, page-reload dev server, docs site | Boink | RS dev reload keeps nothing |
| Testing | `TestHost`, render law, check host, allocation gates, a stress fuzz (at `c4792ca`); `.scm` specs since (2.9 row 4) | `.scm` specs native and in Chrome (616 files), walks, soak, 21 platform fuzz targets, model checks of pure cores | RS | Larger and more systematic |
| Targets | Web, Blitz desktop, DVUI (frozen; template target built), macOS [plan: T10 to T17; T10 built in `85b8dbe`] | Web only; engine package; macOS through roc-native-macos (built, same author) | Boink in count; RS has macOS working now | 2.6 |
| Size | Measured release wasm per app (`--opt=size`), `runtime.js` 26,504 B gzip | No wasm size recorded in the repo; `runtime.mjs` 75,642 B Brotli | Boink on what is recorded | 2.7 |
| Speed | jsbench against Joy (2026-10-12) | js-framework-benchmark adapter; no published numbers | Not comparable | No common run |
| Maturity | No release tag, no outside users | Releases 0.7.0, 0.8.0-rc1, rc2; specs, fuzz, 3 OSes in CI; one downstream user | RS | 2.8 |

### 2.2 Since the first review (2026-11-21)

| Side | Change | Effect on a row of the first review (2.12) |
|---|---|---|
| Boink | W1 to W7 built: labels, `Html.scope`, `.writes`, edit reports (`on_edit`, kind 10), item writes, quiet gone [source: `docs/BOINK_WRITES.md:22`, `:603`] | "Exact edits of a stored list": now built |
| Boink | C1 to C4: `focus_keyed`, fingerprint and `Html` gates removed; DVUI has labels [source: `docs/BOINK_CONSOLIDATE.md:209-216`] | Fewer concepts: `Html` has 73 functions [measured: `packages/html/Html.roc`] |
| Boink | K0, K0b: `computed` decided as O5, no model field [source: `docs/BOINK_CONSOLIDATE.md` 10, 11]; K1 then built (`5eec6e2`) | New row "Derived values" |
| Boink | H0 measured, H1 and H3 designed (read pages) [source: `docs/BOINK_CONSOLIDATE.md` 12] | New row "Many places" |
| Boink | Dev mode D1 to D4 (web, desktop), LSP L1 to L3, schema (T5), DVUI target (T6), animation A4 to A10 and E1 (200 commits) | Templates row stronger; tooling row new |
| RS | 0.8.0-rc1 and rc2: the engine as a package, `EngineHost` for other platforms [source: RS `9543ac6`, `design.md:486-492`] | "Targets": RS now offers its engine to native hosts |
| RS | `Sig.roc`, `FxCore.roc`, `Reconcile.roc`: pure cores, checked against models [source: RS `289f657`, `feff678`, `e940b1f`] | "Maturity": more |
| RS | Table writes in place by `match` (compiler workaround) [source: RS `d5fc9d8`]; but a keyed write still grows with the table in the size build: 39,511 B at 1,000 rows, 327,511 B at 10,000 (roc-lang/roc#12957) | The copy caveat of "Maturity" stays |
| RS | `table_view_counted`; prerendered example pages; the site build reports wasm sizes (not stored) [source: RS `31aa4df`, `b4951ce`, `2b0c4bd`] | "Size": RS now measures, but records no number |
| RS | Engine lines: `Core.roc` 13,284 to 13,111; platform Roc 43,709 to 45,012 [measured] | none |

The verdict of the first review stands: better for some uses, not overall. The rows that moved are "Exact edits" (built), "Derived values" (designed), "Many places" (designed) and "Tooling" (built).

### 2.3 Reactivity model and architecture

| Point | Boink after the plan | RS latest |
|---|---|---|
| Read side | Static. `boink` labels per hole; L3 label scopes; `{x}` that calls a function of `model` reads all [measured: `boink explain` of 2.4.1] | Static too: `elem_reads` computes a site's reads at mount, unmounted branches included [source: RS `design.md:748`] |
| Write side | Static write set per handler, from `boink` or `.writes` [source: `docs/BOINK_WRITES.md:58`] | The set the handler returns [source: RS `design.md:646-660`, `:1238`] |
| Bits | Read pages: 63 local bits per page, write sets as `u32` ids, no cap [plan: H1, H3; `docs/BOINK_CONSOLIDATE.md` 12] | 2 words: layers and cells, each bit modulo the word width; past 64 cells, bits are shared [source: RS `design.md:619-627`] |
| Scale (100 writes) | wide1k: 385 hole calls, ideal 385; today 99,699 [model, plan; `docs/BOINK_CONSOLIDATE.md` 12] | No published count. A shared bit costs an evaluation, then `==` prunes [source: RS `design.md:623-627`] |
| Derived | `computed`: op 16, a table of closures over the value, kept by the block; readers wake only on change [K1 built; K2, K3 plan; `docs/BOINK_CONSOLIDATE.md` 11] | `derive(input, body)`: a layer, an equal recompute stops propagation [source: RS `design.md:1092-1094`] |
| Cost of a derive | Template: +2,067 B for one, +1,653 for the next; L3: +704 B in every app plus +2,126 for the first; engine +700 to +1,100 B [source: `docs/BOINK_CONSOLIDATE.md` 11; engine inferred] | Not recorded |
| Effects (corrected) | `<boink:effect key= on=>` with `ctx.at(...)` writers; a new key cancels the task [plan: X1, X2b; `docs/BOINK_TASK_WRITES.md` 3] | `watch`, `watch_changes`, `resource`, supersession [source: RS `design.md:1095`, `:3139`] |
| Async writes (corrected) | Each write through a `Writer(T)` has the set of its place, fixed at mount; `w.model` is the explicit "all" writer [plan; `docs/BOINK_TASK_WRITES.md` 3.1, 3.6]. Built today: `io.write!(f)` writes all at the root, or the label scope around it in L3 | A reaction returns writes: exact [source: RS `design.md:1236-1240`] |
| Glitches | One top-down pass; derives first, in source order [source: `hostlib/engine/README.md`] | One pass per turn; layers in nesting order [source: RS `design.md:1478-1530`] |
| Engine place | Zig, in the host: `engine.zig` 2,147 + `compile.zig` 1,237 lines [measured] | Roc, in the app: `Core.roc` 13,111, `Sig` 531, `FxCore` 305, `Reconcile` 305, `TableCore` 377, `View` 418, `Seq` 353 [measured] |
| Boundary | Op stream; the host holds the boxed model and the templates' closures | One boxed engine state; the host holds no other Roc value [source: RS `design.md:316-325`] |
| State kinds | One model | Store cells, tables, local state [source: RS `design.md:1197-1203`] |
| Component state | A field in the model, or a part through a lens | `Engine.state` in the view; a props record of cells [source: RS `design.md:1729-1760`] |

| Finding | Label |
|---|---|
| Both sides have static reads. The real difference is the write side: RS learns it from the answer, Boink from the code before it runs | [source, rows above] |
| A no-op key in a template still wakes its labels (`draft todos next` in 2.4.1). `boink` compiles the statements, so it could report the branch that ran (2.9 row 1) | [inferred] |
| RS precision falls past 64 cells; Boink's H3 does not. Both are never wrong | [source: RS `design.md:619-627`; plan H3] |
| RS engine code is in every app; Boink's is in the host once. RS records no wasm size, so the cost is not known | [inferred] |

### 2.4 Writing an app

The app: a counter, a todo list with a filter (all, open, done), a count of open todos, and one HTTP load at start.

#### 2.4.1 Boink template, after the plan

46 non-blank lines, plus a 15-line `app.roc` [measured]. Checked on 2026-11-26: the version with the syntax of that day (`{left(model)}`, `<boink:task name=>`, implicit `event`) passed `boink gen`, `boink explain` and `roc check` [measured: `.tmp/compare/tpl/`, not kept]. Not checked: `{@derived}` (K3), `<boink:effect>` with `ctx.at` and `Writer` (X1, X2b), and the HP form of the handlers below (boink 0.15.0).

```html
<script lang="roc">
import core.Ctx
import core.Io
Todo : { id : Str, title : Str, done : Bool }
Model : { count : I64, todos : List(Todo), filter : Str, draft : Str, next : U64, quote : Str }
shown = |f, t| f == "all" or (f == "open") == !t.done
load_quote! : Io({}), Writer(Str) => Try({}, [Canceled])
load_quote! = |io, w| { ... io.get_text!("/quote") ...; w.write!(|_| text); Ok({}) }
</script>
<script module lang="roc">
init! = |_flags, _ctx| { count: 0, todos: [], filter: "all", draft: "", next: 0, quote: "" }
</script>
{@derived left : U64 = todos.keep_if(|t| !t.done).len()}
<main>
	<button onclick={|_| count = count - 1}>-</button> {count} <button onclick={|_| count = count + 1}>+</button>
	<input bind:value={draft} onkeydown={|e| if e == "Enter" and !draft.is_empty() { todos = todos.append({ id: next.to_str(), title: draft, done: Bool.False }); next = next + 1; draft = "" }} />
	<button onclick={|_| filter = "all"}>all</button> <button onclick={|_| filter = "open"}>open</button> <button onclick={|_| filter = "done"}>done</button>
	<ul>
		{#each todos.keep_if(|t| shown(filter, t)) as todo (todo.id)}
			<li><input type="checkbox" bind:checked={todo.done} />{todo.title}</li>
		{/each}
	</ul>
	<p>{left} left</p>
	<boink:effect key={"quote"} on={|_| ctx.at(quote).run!(|io, w| load_quote!(io, w))} />
	<p>{quote}</p>
</main>
```

What the corrected lines were: `load_quote! : Io(Model) => ...` with `io.write!(|m| { ..m, quote: text })`, and `<boink:effect key={"quote"} writes="quote" on={ctx.run!(load_quote!)} />`. In the decided design a task with one path gets `io : Io({})` plus one `Writer(T)` (decision 2); `ctx.at(quote)` makes the lens and the labels from one path, so `writes=` goes (`docs/BOINK_TASK_WRITES.md:64-83`, `:814-821`). Where `Writer` is imported from is not fixed yet (a core type module in Y0b, `docs/BOINK_TASK_WRITES.md:675`).

#### 2.4.2 Boink hand-written L3, after the plan

90 non-blank lines [measured: `.tmp/compare/l3/app.roc`, not kept]. The variant of that day (with `Html.scope("todos", text_of(left))` and `Html.task`) passed `roc check` (nightly 2026-11-15) [measured]. The [plan] lines are `Html.computed` (K2) and `Html.effect` (X1). The `Html.effect` line shows the X1 form with `Io(s)`; after decision 1 an L3 task writes through `Writer.of(io, k, lens)` (`docs/BOINK_TASK_WRITES.md:672-680`), and the exact L3 call is not designed yet.

```roc
view = Html.el("main", [], [
	Html.scope("count", Html.el("div", [], [
		Html.el("button", [Html.on_click(|m| { ..m, count: m.count - 1 })], [Html.text("-")]),
		Html.text_of(|m| m.count.to_str()),
		Html.el("button", [Html.on_click(|m| { ..m, count: m.count + 1 })], [Html.text("+")]) ])),
	Html.scope("draft", Html.el("input", [Html.prop_of("value", |m| m.draft), Html.on_input(|v, m| { ..m, draft: v }),
		Html.on_shape("keydown", add).writes("draft /todos /next")], [])),
	Html.scope("/filter", Html.el("div", [], [link("all"), link("open"), link("done")])),
	Html.el("ul", [], [Html.scope("/filter", Html.switch(|m| m.filter, todo_list))]),
	Html.computed(left, |n| Html.el("p", [], [Html.text_of(|_| "${n.to_str()} left")])),
	Html.scope("quote", Html.effect(|_| "quote", |_, io| load_quote!(io))),
	Html.scope("quote", Html.el("p", [], [Html.text_of(|m| m.quote)])) ])
todo_list = |f| {
	item = if f == "open" Html.show(|t| !t.done, row) else if f == "done" Html.show(|t| t.done, row) else row
	Html.scope("/todos", Html.each(Lens.new(|m| m.todos, |m, g| { ..m, todos: g(m.todos) }), |t| t.id, item)) }
row = Html.el("li", [], [Html.el("input", [Html.attr("type", "checkbox"), Html.bool_of("checked", |t| t.done),
	Html.on("change", |v, t| { ..t, done: v == "true" })], []), Html.text_of(|t| t.title)])
# plus Model, init!, left, add, link, load_quote! (as in 2.4.1)
```

#### 2.4.3 roc-signals

100 non-blank lines in `Demo.roc` plus 5 in `main.roc` [measured: `.tmp/compare/rs/`, not kept]. Written from RS `www/samples/todos/Todos.roc`, `state.roc:86-91` and `time/TimeApp.roc:28-40`. Not checked: roc-signals needs nightly 2026-11-24 (its `Blueprint.lock`), and the only compiler here (2026-11-15) stops before type checking with "missing platform required type `Store`", also on RS's own `www/samples/todos/main.roc` [measured]. Every call in it has the signature that RS `platform/Engine.roc` and `platform/Html.roc` give [source].

```roc
Demo := [DemoStore].{
	Todo : { title : Str, done : Bool }
	store = Engine.store(Demo.DemoStore, { count: Engine.cell(0.I64), todos: Engine.table(Table.empty({})),
		next: Engine.cell(0.U64), draft: Engine.cell(""), quote: Engine.cell("") }.Engine.Cells)
	cells = Demo.store.cells()
	adding : {} -> Signal(ctx, { title : Str, next : U64 }) where [ctx.store : () -> Engine.Reach(ctx, _)]
	adding = |{}| { draft: Demo.cells.draft.signal(), next: Demo.cells.next.signal() }.Signal.map(|{ draft, next }| { title: draft.trim(), next })
	added = |{ title, next }| if title.is_empty() [] else [Demo.cells.todos.update(|t| t.insert(next, { title, done: Bool.False })),
		Demo.cells.next.set(next + 1), Demo.cells.draft.set("")]
	plan = |showing| Engine.sort_by({ keep: |_, todo| match showing { All => Bool.True  Open => !todo.done  Done => todo.done }, sort: |key, _| key })
	open_count = |t| t.fold(0, |n, _, todo| if (todo.done) n else n + 1)
	list : {} -> Elem(ctx) where [ctx.store : () -> Engine.Reach(ctx, _)]
	list = |{}| Engine.state(All, |showing| Html.div("list", [
		Html.button("all", [], showing.update(|_| All)), Html.button("open", [], showing.update(|_| Open)),
		Html.button("done", [], showing.update(|_| Done)),
		Html.ul([], [Engine.table_view(Demo.cells.todos, { query: showing.signal(), plan: Demo.plan, window: Engine.const(Engine.every_row) },
			|_key, todo| Html.li([], [
				Html.checkbox(todo.signal().map(|t| t.title), todo.signal().map(|t| t.done), [], todo.set_value(|t, on| { ..t, done: on })),
				Engine.text_s(todo.signal().map(|t| t.title))]))])]))
	view = |{}| Html.div("demo", [
		Html.button("-", [], Engine.does([Demo.cells.count.update(|n| n - 1)])),
		Html.span_s(Demo.cells.count.signal().map(|n| n.to_str()), []),
		Html.button("+", [], Engine.does([Demo.cells.count.update(|n| n + 1)])),
		Html.form("New todo", [Html.on_submit(Engine.handle_by(Demo.adding({}), |at, _| Demo.added(at)))],
			[Html.text_input(Engine.const("Title"), "text", Demo.cells.draft.signal(), [], Engine.handle(|typed| [Demo.cells.draft.set(typed)]))]),
		Demo.list({}),
		Engine.derive(Demo.cells.todos.signal().map(Demo.open_count), |n| Html.p_s(n.map(|c| "${c.to_str()} left"), [])),
		Engine.watch(Engine.const({}), |_| [Engine.http_body({ url: "/quote", timeout: Ms(5000) })],
			Engine.react(|_, res| [Demo.cells.quote.set(res ?? "failed")])),
		Html.p_s(Demo.cells.quote.signal(), [])])
	program = Engine.program_store({}, |_boot| Demo.store, |_boot| Demo.view({}))
}
```

#### 2.4.4 Counts

| | Boink template | Boink L3 | RS |
|---|---|---|---|
| Non-blank lines [measured] | 46 + 15 (`app.roc`) | 90 | 105 |
| Concepts for a beginner [inferred] (corrected) | 9: model record, `init!`, holes `{e}`, `{#each as (key)}`, `on<event>={\|e\| statements}`, `bind:`, `{@derived}`, `<boink:effect>` with `ctx.at`, a task with `Io({})` and `Writer` | 11: `View`, `el`/`text`/`text_of`, handlers `s -> s`, `Lens` and `each`, `show`/`switch`, `scope` labels, `.writes`, `on_shape`, `computed`, `effect`, `Io` | 13: `Program`, store and `Cells` builder, `cell`/`table`, `Signal` and `map`, `Elem` with context types, `where ... Reach`, `State` reducers, `Write` lists and `handle`/`handle_by`/`does`, `Table`/`QueryPlan`/`table_view`/window, `when`, `derive`, `watch`/`Ask`/`Reaction` |
| What can go wrong silently (corrected) | Nothing in the template (the earlier `writes=` promise is gone) | A wrong label or `.writes` is a stale page in release (`boink check` reads it; the check host finds it) | A wrong cell of the right type (RS `design.md:1777-1781`) |
| Labels needed for speed | None | Yes, by hand | None (generated) |
| API size [measured] | 73 `Html` functions | same | `Engine` 111 functions and 54 types, `Html` 65 |

### 2.5 Tooling

| Tool | Boink | RS |
|---|---|---|
| Templates | `.boink` with Svelte syntax; errors at the `.boink` line through the `.roc.map` [source: `docs/BOINK_WRITES.md:23`] | Markup literals: a string checked at compile time by roc-parser; no handlers or dynamic structure inside [source: RS `design.md:4186-4268`] |
| Template errors | `boink` errors (COMPONENT PROP, UNKNOWN ELEMENT with a hint, schema checks) and Roc errors mapped back | A compile error at the literal with line and column; not checked in an uncalled view (#13003) [source: RS `design.md:4208-4213`, `:5736`] |
| Editor | `boink lsp`: diagnostics across files, completion from the schema, hover with read and write sets; tree-sitter grammar; Zed extension | Roc's own tools only [inferred: no LSP in RS `cli/`] |
| Explain | `boink explain [--json]`: the read and write set of every hole and handler [measured] | Work counters in specs [source: RS `design.md:5760-5763`] |
| Dev mode | `boink dev`: markup edits with no build (median 48 ms save to paint), the model kept over a build and a refresh, web and desktop [source: `docs/BOINK_WRITES.md:22`] | `signals serve`: rebuild and page reload; "nothing of the running app is carried across a code change" [source: RS `cli/Serve.roc:16-21`] |
| Unit tests | Handlers are pure `s -> s`: plain `expect`; `TestHost` drives a view; `View.render` | Decisions are pure: `store.after(writes)` with `expect` [source: RS `design.md:1267-1281`] |
| UI tests | e2e in Chrome with the render law (live DOM equals `View.render`), hole call and allocation gates (37 e2e tests) [measured: `tests/e2e/`]; `.scm` specs since (2.9 row 4) | `.scm` specs, run natively in milliseconds and replayed in Chrome; 616 files in the repository, 264 in `examples/*/specs` [measured]; `Dom.roc` oracle |
| Fuzz and long runs | Stress fuzz under the check host (random clicks) [source: `docs/TEMPLATES_DESIGN.md`]; keyed plan and LIS fuzz since (2.9 row 5) | Walks, soak, 21 platform fuzz targets and 47 fuzz files, model checks of pure cores [measured; source: RS `289f657`] |
| Debugging | Check host: `verify` lines name a broken promise and the paths [source: `docs/BOINK_WRITES.md` 3.6] | Contract errors with a class and text; `dbg`; fault overlay in the dev page [source: RS `design.md:4591`, `cli/dev-client.js`] |
| First page | Server render plus hydration example (`examples/hydrate/`) | Build-time prerendered first page, adopted by the engine [source: RS `design.md:1866`, `b4951ce`] |

### 2.6 Targets

| Target | Boink | RS |
|---|---|---|
| Web | Built | Built (the product) |
| Linux desktop | Blitz desktop (in development, parity tests); DVUI (frozen, also a template target, T6) [source: `README.md:5-8`] | Non-goal in RS; "a GUI platform can use the engine package" [source: RS `design.md:305-307`] |
| macOS | Plan T10 to T17: AppKit views from roc-native-macos on Boink's engine, then a Mac developer [plan; `docs/TEMPLATE_TARGETS.md:290-297`]. T10 built (`85b8dbe`) | roc-native-macos runs the RS engine on AppKit, with a windowed list flat to 1,000,000 rows [source: `docs/TEMPLATE_TARGETS.md:65-81`] |
| Native test runner | Desktop and DVUI script drivers; the native `.scm` runner on `TestHost` (SP1) | Spec runner on Linux, macOS, Windows [source: RS `design.md:499-525`] |
| Workers | No (Roc on the main thread; desktop tasks are fibers) | Web Workers with the same module [source: RS `README.md:9-10`] |
| Cost of a new target | An adapter: `H`, an applier, events, effects, a schema [source: `hostlib/engine/README.md`, "Add a target"] | A platform over `EngineHost` that applies the command stream [source: RS `design.md:486-492`] |

### 2.7 Performance and size

| Number | Boink | RS |
|---|---|---|
| Release wasm, `--opt=size`, raw bytes | counter 65,452; jsbench 89,358; L3 TodoMVC 110,648; template TodoMVC 93,975 (at `c4792ca`) [source: `docs/BOINK_WRITES.md:596-603`; `docs/BOINK_CONSOLIDATE.md:923-927`]. Current record: `perf/sizes.tsv` | Reported by the site build since `2b0c4bd`, not stored in the repo. No number to compare |
| With the plan | +700 to +1,100 B engine (O5), +300 B (H1), +800 B (H3) per app [plan; inferred budgets: `docs/BOINK_CONSOLIDATE.md` 11, 12] | none |
| Runtime script, gzip -9 | `runtime.js` 83,219 B raw, 26,504 B [measured] | `runtime.mjs` 335,454 B raw, 92,378 B [measured] |
| Runtime script, Brotli 11 | 22,847 B (`perf/sizes.tsv`, `1ae000e`, 2026-11-26) | 75,642 B [source: RS `scripts/src/runtime-sizes.tsv`] |
| Benchmark | jsbench against Joy, headless Chromium, `--opt=speed`, check host with `?nocheck`, median of 10: create 1k rows 5.4 ms script, select 0.1 ms, swap 0.2 ms (2026-10-12) [source: `docs/BOINK_SIGNALS.md:797-822`; section 5] | js-framework-benchmark adapter (`--opt=speed`), DOM checks only; no published times [source: RS `benchmarks/js-framework-benchmark/roc-signals-keyed/README.md`] |
| Copies of large values | `copies_test`: below 4 KB written after a handler on 400 KB lists [source: `docs/BOINK_SIGNALS.md` 7.4] | A keyed table write grows with the table in the size build (39,511 B at 1,000 rows, 327,511 B at 10,000; #12957); local-state list writes copy (#13012) [source: RS `d5fc9d8`; `design.md:5722`, `:5733`] |

No speed comparison is possible: there is no common run. The runtime script ratio is a fact: about 3.5 in gzip, about 3.3 in Brotli 11. The wasm ratio is not known [inferred: the RS engine in Roc is in each app, so its wasm is likely larger].

The planned common run (`docs/BOINK_BENCHMARKS.md:142-156`): js-framework-benchmark keyed CPU groups 01 to 09 and the memory group, plus shipped bytes (runtime JS and entry wasm, Brotli 11 with Node `zlib`), on one machine in one session, both release and `--opt=speed`, at jfb `0f4e789`. Boink's entry is the template app `examples/jsbench_tpl` on the `release-ops` host; RS's is `roc-signals-keyed`, with one bounded attempt to build it here (Q4). Hole calls and allocations are not compared: RS has no such counter. User decision (2026-11-26): local runs only, nothing is submitted to krausest/js-framework-benchmark (Q1).

### 2.8 Maturity

| Item | Boink | RS |
|---|---|---|
| Releases | Release script and bundles; no tag [measured: `git tag`] | 0.7.0, 0.8.0-rc1, 0.8.0-rc2 [measured] |
| Users | None outside: "there are no outside users" [source: `docs/BOINK_CONSOLIDATE.md:21`] | roc-native-macos uses the engine [source: `docs/TEMPLATE_TARGETS.md:69`] |
| Tests | 37 e2e, 45 `boink` golden cases, unit, LSP, desktop, DVUI, parity [measured: `tests/`] | 616 `.scm` specs, contract tests, fuzz, walks, soak; CI on Linux, macOS, Windows [measured; source: RS `design.md:5658-5668`] |
| Docs | Design docs in `docs/` | A site with a guide, API docs and compiled samples [source: RS `design.md:5683-5686`] |
| Examples | 42 entries in `examples/` (14 directories) [measured] | 14 apps in `examples/` (conduit, kanban, spreadsheet, million-row explorer) [measured] |
| Compiler exposure | Pinned nightly in `tools/roc` | A table of 30 compiler issues with workarounds [source: RS `design.md:5687-5747`] |

### 2.9 What Boink could take from roc-signals

The rows and decisions of the review, complete. The status column is from `git log` at `c5cce9d`.

| Rank | Idea | Reason | Decision and design | Status |
|---:|---|---|---|---|
| 1 | Write sets from what a handler did, for template statements: `boink` emits a report for the branch that ran (`docs/BOINK_WRITES.md` 8, "Write labels at run time") | It closes RS's main precision lead with no new user type. `boink` already compiles the statements | Taken: each arm gets a write set; the engine uses the union of the arms that ran. Never wrong: the static set stays the upper bound. L3 gets nothing new (a user report would be a third promise). V1, V2 budgets: user, 2026-11-26 (`docs/BOINK_RUN_WRITES.md:7-17`) | V0 probe (`aef4126`), V0f redesign (`18f002a`); built: V1 engine (`4a21c8c`), V2 boink 0.17.0 (`c347eb9`, `match` branches are arms too since R1), V3 template TodoMVC (`1fabf5a`), V3d desktop copy (`d764c9b`), V3c calculator gate; `docs/BOINK_RUN_WRITES.md` 14 to 17 |
| 2 | Labels checked at build time for L3, in `boink check` only. `boink` gets the real `Model` paths from its own parse: its script scan (P3) already reads the model's fields and their type text, and is extended to the full path tree. Step L0 compared it with `roc glue` and chose `boink`'s own parse (`694668d`): under 10 ms per run against about 1 s, and glue fails on a `Model` with an optional field. `boink` checks every label in `Html.scope` and `.writes` against the paths, and the common code shapes: the field of a `Lens.new` getter is under its scope label, and the fields of a handler's record update are under its `.writes`. Code it cannot read is reported as not checked | It narrows the soundness gap of hand-written L3, which RS does not have (its lenses are generated from the state description, RS `design.md:683-697`), with no new code or syntax for the user. The run-time check host stays the backstop | User decision (2026-11-26): no generated lenses or scopes for L3, because L3 is not a priority and templates are the tool for writing apps; an L3 developer gets only the check (`docs/BOINK_CONSOLIDATE.md` 13) | L0 (`694668d`), L1 (`da57d39`), L2 (`301cff1`), L1b (`5ffe12e`) built |
| 3 | Not taken: requests as data (RS `design.md:2587-2632`: handlers never start a request; an outbox in the state, `watch`/`on_post` sites that turn values into requests, reactions as reducers) | RS replies are exact, but the outbox and the sites are a second mechanism beside handlers. Plain tasks read as plain code, and with places and per-write sets their writes are as precise as RS replies, with no promise in templates and no rule that depends on where the task's code lives | Chosen in its place (user, 2026-11-26): plain direct-style tasks whose write sets are known by construction. A task gets the place where it starts and no other, so its type lets it write only that place. In a template, `ctx.at(p1, p2, ...)` makes the lens and the labels from one path list, so they cannot disagree and need no promise (`writes=` goes). Each write has its own set from the start: a write of `busy` wakes only the readers of `busy`, not those of `hits`, with set ids fixed at mount (H1). The same mechanism serves tasks started by handlers and effect nodes. In L3 the place's labels stay a promise, checked by `boink check` (row 2). Templates also get promises as blocks, as Svelte's `{#await}`. Later decisions the same day (`docs/BOINK_TASK_WRITES.md:814-821`, `:879-894`): the opaque `Writer(T)` per written place with `write!`, `defer!`, `read!`, `when!`; effects through `io : Io({})`; no `Io(T)` task form; an empty own set for a node whose task has writers (8 hole calls per search run against 16); `Derive` and `Await` as two `View` variants | Probes Y0 (`1e9f252`), Y0b (`b63d331`), AW0 (`1f98de3`), AW0b (`ab922ec`), AW0c (`bde0ba8`); X1, X2b, AW1 to AW3 open |
| 4 | The `.scm` spec format (a Scheme-style list of steps: locators, actions, checks, stubbed effects; RS `design.md` "The `.scm` spec language") as Boink's one UI test format. One spec runs on every runner: natively on `TestHost` (milliseconds, no browser), on the web through `roc-playwright` (its locators and actions in place of the JavaScript snippets of `tests/e2e/*.roc`), and on the desktop and DVUI script drivers, whose step scripts (`click`, `expect text`, `expect law`, `expect calls`) move to `.scm`. Boink keeps its own checks as spec steps: the render law and hole call counts. Then walks (seeded random events) and soak | One spec on every host tests Boink's main promise, one meaning on all targets, directly. Today each host has its own test format, and the web tests check through JavaScript strings. RS finds engine faults in long sessions with walks; Boink's stress fuzz is one app. `TestHost` is the base for the native runner; it needs a small DOM model and stubbed effects | Adopted by the user (2026-11-26) (`docs/BOINK_SPECS.md:5-14`) | SP0 (`ad24d29`), SP1 (`9252006`), SP1b (`0c38ed8`), SP1c (`eeca4d0`), SP2 (`c536ab8`), SP2c (`d7b695e`) built; a `roc-playwright` PR is open upstream; SP3 open |
| 5 | Fuzz the pure parts of the engine against a model (keyed plan, LIS, read pages) | RS did this for `Reconcile` and `FxCore` (`289f657`). H3 adds page caches: a model check fits | Taken (`docs/BOINK_SPECS.md:5-14`) | FZ1 (`b22477a`): 10 seeds, 20,000 plan cases, 10,000 `markStay` cases |
| 6 | A keyed table with sorted and filtered views, as a package | RS's tables are O(changes) for sorted views; Boink's filtered list pays a keys call. `docs/BOINK_WRITES.md` 8 keeps it for lists over 100k items | Designed: `packages/table`, a `Table(k, v)` value in a model field with a short log of its writes; each view a derived place that moves only the changed keys, O(c log n). Copied from RS: the write functions, query as data, ordered keys in chunks, rebuild rules. Not copied: store cells and turns (they break the one-model rule). The build waits for the user (Q4) (`docs/BOINK_TABLES.md:7-20`, `:158-185`) | Design only |
| 7 | Record the published sizes and times in the repo, with their conditions | RS does not; Boink does for sizes, not for speed against other frameworks. An official js-framework-benchmark run would let both be compared | Designed: `perf/`, `scripts/perf-record.sh`, a size gate in CI, a local jfb run (2.7). User decision (2026-11-26): no submission to krausest/js-framework-benchmark (`docs/BOINK_BENCHMARKS.md:5-16`, `:190`) | BM0 and BM1 built (`93e646c`); BM2 to BM6 open |

### 2.10 Where Boink's choice is better

| Rank | Choice | Reason |
|---:|---|---|
| 1 | Templates that infer every label | The 2.4.1 app needs no lens, label, context or cell; reads and writes are exact by construction. RS needs a store, signals and context types for the same app |
| 2 | No framework type in a user's signature | `View(Model)` and `s -> s` against `Elem(ctx)`, `State(ctx, s)` and `where [ctx.store : ...]` on each view function. Components compose by lens |
| 3 | One engine in the host for all targets | 3,384 lines of Zig shared by web, Blitz, DVUI and macOS; an app carries no engine code. RS compiles about 15,400 lines of engine into each app, and its compiler issues list code size as the main open cost (RS `design.md:5746-5749`) |
| 4 | Dev loop | A markup edit paints in 48 ms with the model kept; RS reloads the page and keeps nothing |
| 5 | Exact at scale [plan: H3] | Read pages keep 0 extra calls at 1,000 and 10,000 places; RS bits are shared past 64 cells |
| 6 | Direct-style async | Plain task code with `io` for effects and writers for writes, structured concurrency, cancel by block; RS splits a request into a plan and a reaction |
| 7 | `computed` without a model field and without a lens [plan: K2, K3] | Same rule as RS `derive`, one line in a template, and the keep codec does not change |

What keeps Boink from becoming roc-signals (`docs/BOINK_WRITES.md:651`): one model, a handler is `s -> s`, parts compose by lens, no framework type in a user's signature. Local state as more roots, write sets in user code, or cells would cross that line. Rejected for this reason: a signal graph and context types (`docs/BOINK_WRITES.md:620`), store cells and turns (`docs/BOINK_TABLES.md:184`), and `boink` emitting roc-signals code as a second back end (`docs/TEMPLATE_TARGETS.md:142`).

### 2.11 Method of the second review

| Step | Detail |
|---|---|
| roc-signals | `git pull --ff-only` from `e23f5c6` to `57a4137`; read `README.md`, `design.md` (architecture, state, propagation, components, tooling, limits), `cli/`, samples, and the 37 commit messages |
| Boink | Read `README.md`, `hostlib/engine/README.md`, `docs/BOINK_WRITES.md`, `docs/BOINK_CONSOLIDATE.md`, `docs/TEMPLATE_TARGETS.md`, `docs/ANIMATION_ENGINES.md`, `docs/DEV-MODEL-KEEP.md` |
| Code checks | Sample files in `.tmp/compare/` (not committed). `boink gen` and `boink explain` on the template; `roc check` (nightly 2026-11-15, capped) passed on the template app and the L3 app; the RS app could not be checked (2.4.3) |

### 2.12 First review (2026-11-21)

An independent review read the "writes" design, the code, and roc-signals at `e23f5c6`. It built and ran nothing. Verdict: the design, built as written, is better for some uses, not overall. The flaws it found were fixed in the design (`docs/BOINK_WRITES.md:653-668`).

| Axis | Better | Why |
|---|---|---|
| Templates | Boink | No lenses, no labels to write, exact by construction |
| Composition | Boink | `focus(lens, view)`, against context types and `where` clauses on each view function |
| Size and cost | Boink, on what is recorded | The engine is in the Zig host and measured. RS compiles its engine (`Core.roc`, 13k lines) into each app and records no wasm sizes |
| Exact edits of a stored list | Boink, when built (built since) | RS's plain `each` compares O(n) items, and its own benchmark app uses it |
| Soundness of hand-written code | RS | Its lenses are generated and its write set is the handler's answer; in Boink a label is a promise |
| Writes that depend on what the handler did | RS | Boink labels are fixed for a handler |
| Replies at the root | RS | Exact there; "all" in Boink |
| Local state | RS | A non-goal in Boink |
| Large sorted or filtered lists | RS | Its tables; in Boink a computed list pays a keys call |
| Maturity | RS | Built, with specs and fuzz targets. In shipping builds its table and local-state writes copy (roc-lang/roc#12957, #13012) |

## 3. Svelte

Boink's templates take Svelte's syntax; expressions in them are Roc. Its reactivity is close to Svelte 3's dirty bits, made safe by purity and lenses. Read, not run.

### 3.1 Reactivity

| Point | Svelte | Boink | Source |
|---|---|---|---|
| Dirty bits | Svelte 3 and 4: one bit per component variable, set by the compiler where it sees an assignment (`$$invalidate`), at run time | The `u64` mask of a hole is the same idea; the mask of a handler is known before it runs, from its write set | `README.md:187`, `:215-221` |
| Why Svelte 3 stopped | JavaScript is mutable and has aliasing: the compiler cannot see a write inside a function in another module, or through an object reference. Svelte 5 went back to signals at run time (runes) | Pure `s -> s` handlers, lens lifting (a static upper bound on what a handler writes), labels on places, immutable values, and Roc's in-place update close the gap | `README.md:221-235` |
| Granularity after the planned steps | Svelte 5: the signals written and the effects that depend on them | Close to Svelte 5 for root writes; coarser where write sets are static and conservative (E1), for code with no write set (E2), and for a root `map` over a list (E3) | `docs/BOINK_SIGNALS.md:877-905` |
| Read and write sets | Svelte 5: a write reaches only its readers | `boink` states the root fields each hole reads and each handler writes; a hole that reads no written field is not called (M4) | `docs/TEMPLATES_DESIGN.md:477` |
| Derived values | `$derived` recomputes from nothing | The same (E4, accepted 2026-11-22). `{@derived left : U64 = ...}` takes Svelte 5 `let left = $derived(...)` as its reference; it is cached, cut off by `==`, with no model field | `docs/BOINK_SIGNALS.md:907`, `docs/BOINK_CONSOLIDATE.md:125` |
| Precision | Signals: exact at run time | An upper bound plus an equality check | `README.md:239` |

### 3.2 Templates and output

| Point | Svelte | Boink | Source |
|---|---|---|---|
| Route | Svelte syntax with JS | A generator to the core IR, indexed (one `match` for holes, one for handlers): 120,791 B golden, -15 %. Rejected: a run-time parse, `from_quote`, a generator to L3 calls (142,028 B) | `docs/TEMPLATES_DESIGN.md:5-20` |
| Output per component | Svelte 4: `create`, `mount`, `update`, `destroy` per component, small runtime. Svelte 5: a template string and effects that call runtime helpers (`$.template`, `$.each`, `$.set_text`) | The Svelte 5 runtime already exists as layer 1 (the Zig host and `runtime.js`): template ops cloned, slots, keyed reconcile with LIS, `switch`. The extra code per component is typed lifting, the Roc form of Svelte 4's per-component code | `docs/BOINK_LAYERS_AND_TEMPLATES.md:144-162` |
| `class:` | The Svelte directive | `class:x={c}`; no string sugar | `docs/TEMPLATES_DESIGN.md:34` |
| Text holes | Prints numbers | Any type with `to_str` | `docs/TEMPLATES_DESIGN.md:35` |
| Handlers | `onclick={() => count++}` | `onclick={\|_\| count = count + 1}`: a Roc lambda parameter and a statement body (HP) | `docs/TEMPLATES_DESIGN.md:216` |
| `use:` actions | Run host code on mount | Not proposed: `boink` has no host code per element | `docs/BOINK_SCHEMA.md:140` |
| `{#await}` | Pending, then, catch; pending shown again on a new key; SSR shows the pending part | `{#await}`, `{:then}`, `{:catch}`, `key=`, the same two choices (Q6, the static render). The state lives in the block, not in the model; a new key cancels the task | `docs/BOINK_TASK_WRITES.md:267-322`, `:352` |
| Media queries in code | Svelte 5 `MediaQuery`, `prefersReducedMotion`: the current value at once, then changes; a server fallback | `Html.on_scheme` and a reduced-motion helper: a `Sub` with typed data; the static render uses the model's default | `docs/COLOR_SCHEME_DESIGN.md:55-62` |
| Shared state | Svelte stores | The `shared` field of the one model and composables (section 7) | `docs/BOINK_SHARED_STATE.md:12-18` |

### 3.3 Animation

Decisions of 2026-11-23 (`docs/ANIMATION_DESIGN.md:272-283`) and of the engines design (`docs/ANIMATION_ENGINES.md:296-308`).

| Topic | Svelte | Boink |
|---|---|---|
| Syntax | `transition:`, `in:`, `out:`, `animate:`, `\|local`/`\|global` | Svelte's names, plus `transition:css` as the Tailwind path |
| Interrupted outro | Reverses | Reverses |
| Leaving block | Elements stay until their transitions end | A leaving block, frozen (no hole calls), kept until the host says its animations ended |
| Intros on first render | Off unless `mount(..., { intro: true })` | Off by default, with an app option |
| Built-ins | `fade`, `fly`, `slide`, `scale`, `blur`, `flip`; affine in `t` [inferred] | The same, as 3 to 6 lines of Roc each on `Anim.between`; 2 exact keyframes in place of 26 samples |
| Custom curves | `css(t, u)` sampled into keyframes; `tick` per frame, not recommended | `Anim.custom`, 26 samples; no `tick` |
| `animate:` functions | `fn(node, { from, to }, params)` called with real rects at each FLIP | A Roc function called once at view build with a symbolic delta (`var(--boink-dx)`); no Roc call at run time |
| FLIP duration | Distance-based (`sqrt(d) * 120`) | Not in v1 |
| Name shadowing | A JS import shadows a built-in | A `<script>` name shadows a built-in; `boink explain` shows the source |
| Values | `tweened`, `spring` | `Tween` and `Spring` values in the model, stepped by a frame subscription while they move |
| Roc or JS per frame | `tick` only | Zero Roc calls per frame for CSS animation |

## 4. Solid

Read, not run.

| Point | Solid | Boink | Source |
|---|---|---|---|
| Reactivity | Signals: one binding per signal; the runtime records reads | Static read and write sets; the same granularity for views, no signal objects | `README.md:199-206` |
| Template output | A template string (`template()`), `insert` and `effect` calls on the `dom-expressions` runtime; close to Svelte 5 output | Template ops cloned by `runtime.js`; holes and handler closures in Roc | `docs/BOINK_LAYERS_AND_TEMPLATES.md:150-152` |
| Selection in a keyed list | `createSelector` | `each_sel`: 7 hole calls and 2 DOM writes for "select row" in jsbench | `docs/BOINK_SIGNALS.md:147`, `:819` |
| Keyed lists | `<For>`: O(n), compares references, allocates nothing | The keys hole makes n keys that the host compares: O(n) with allocation. Accepted (E5); a write that misses the key fields skips it, and edit reports skip it for stored lists | `docs/BOINK_SIGNALS.md:908` |
| Derived values | A memo recomputes from nothing | The same (E4, accepted) | `docs/BOINK_SIGNALS.md:907` |
| Shared state | Context | The `shared` field and composables (section 7) | `docs/BOINK_SHARED_STATE.md:16` |

## 5. Joy

Joy (`github.com/niclas-ahden/joy`) is a Roc web platform with the Elm contract: `init`, `update : Model, Msg -> (Model, List(Effect(Msg)))`, `view : Model -> Html(Msg)` and `subscriptions` (`joy:platform/main.roc:1-7`). Each update runs `view(model)`, builds a full tree and diffs it (keyed, LIS; `lazy` skips a region when the thunk and its capture bytes are equal: `joy:host/host.rs:1523`, `:2028`, `:2161`). Its view package is joy-html. Joy has no template language: the "templates" of the 0.35.0 release are project starters for `./joy init`.

Status: Joy 0.35.0 (`feab8c2`, published 2026-11-24) and joy-html 0.18.0 (`736ee7b`, 2026-11-23) against Boink `628ae29` (boink 0.17.0), 2026-11-30. Sections 5.1 to 5.3 are older: they compare Boink with a fork of Joy 0.34 whose host was ported from Rust to Zig. The fork was the regression baseline and the source of shared host code, and it is being removed from this repository. Boink's stage 1 ran Shpadoinkle continuations as Joy's `Msg` (`docs/BOINK_SIGNALS.md` 3.2).

### 5.1 Cost per update

| Operation | Joy | Boink block host |
|---|---|---|
| Toggle one item of n | Build an n-row tree, diff n rows | Holes of that item plus ancestors |
| Add an item at the root | Full view and diff | With a shape write: one keys call, O(n) key compare in the host, the root holes and the new item's holes, one block clone |
| Allocation per update | The whole tree | Changed strings only |

Hole calls before and after the block work: TodoMVC add one item 412 to 496 down to 16; swap rows in jsbench 3,002 down to 2 (`docs/BOINK_SIGNALS.md:655-666`).

### 5.2 jsbench against Joy

The fork's copy of Joy's `tests/apps/jsbench_keyed.roc` (upstream: `joy:tests/apps/jsbench_keyed.roc`) against `examples/jsbench/app.roc`, with `zig build bench` of that date; same labels, seed, ids and DOM. Not run against 0.35.0. Headless Chromium, `--opt=speed`, `?nocheck`, median of 10 runs (5 for 10k rows), 2 warmup runs. The bench builds the check host and turns the check off; it is not the release host (`docs/BOINK_BENCHMARKS.md:29`). Run of 2026-10-12. "script" is the click (host and DOM writes); "total" adds style and layout. Times in ms. Source: `docs/BOINK_SIGNALS.md:797-822`.

| Operation | Joy script | Boink script | Joy total | Boink total |
|---|---:|---:|---:|---:|
| create 1k rows | 5.5 | 5.4 | 23.5 | 24.0 |
| replace all 1k rows | 8.0 | 7.1 | 24.1 | 26.5 |
| update every 10th row | 0.6 | 0.7 | 17.0 | 18.7 |
| select row | 0.4 | 0.1 | 17.2 | 0.2 |
| swap rows | 0.8 | 0.2 | 17.8 | 18.3 |
| remove row | 0.7 | 0.2 | 17.1 | 18.6 |
| create 10k rows | 52.9 | 48.4 | 246.6 | 250.5 |
| append 1k rows | 5.8 | 5.7 | 38.7 | 41.3 |
| clear 1k rows | 3.4 | 3.3 | 3.5 | 3.4 |

Boink "script" is equal within noise or less for each operation; the larger gains are "select row", "remove row" and "swap rows". Noise is about 0.5 ms on "script" and more on "total".

### 5.3 Size

Bytes, release, measured 2026-10-12 with `scripts/roc-build-app.sh` (`docs/BOINK_SIGNALS.md:668-730`, `:839`):

| App | Boink `--opt=speed` | Boink `--opt=size` | Joy `--opt=speed` | Joy `--opt=size` |
|---|---:|---:|---:|---:|
| counter | 78,717 | 70,867 | 26,760 | 23,429 |
| TodoMVC | 156,934 | 132,011 | 86,814 | 81,360 |
| jsbench | 118,557 | 102,425 | 86,198 | 78,393 |

The TodoMVC gap was about 70 KB: Roc code +39.6 KB (lift closures per zoom, box workers, lowering), data +11.7 KB, host +11.6 KB, builtins +4.2 KB. The boxy runtime is in Joy too. The template compiler's indexed form (TodoMVC 126,753 B speed) and the op list emitted in place of `Template.lower` cut the gap (`docs/BOINK_LAYERS_AND_TEMPLATES.md:203-222`). No size of 0.35.0 is recorded here; current Boink sizes are in `perf/sizes.tsv`. Joy's README gives 27.5 KB Brotli for everything its keyed jfb page loads, of which 22.1 KB is wasm and 5.0 KB the runtime (`joy:README.md`, "Performance", a local run; of 0.33 by the review) [source]. It is not comparable with Boink's record, which is another app and raw wasm (`todomvc_tpl` 103,457 B raw; `runtime.js` 23,651 B Brotli; `perf/sizes.tsv`). Joy's runtime alone is far smaller than `runtime.js`.

### 5.4 Views and programming model

| Point | Joy 0.35.0 | Boink | Ahead |
|---|---|---|---|
| Syntax | Function calls, `div([class("x")], [text(s)])`, `class_list` | Markup, `{e}`, `class:`, `style:`, or L3 calls | Boink templates; L3 equal |
| Match on a tag union | Roc's `match` in the view: payloads bound, exhaustive | `{#if}` with predicates; L3 `switch_on` binds no payload. `{#match}`: JF5, after the design JD1 [plan] | Joy |
| Children of a component | A `List(Html(msg))` argument | A compile error (COMPONENT, `zig/boink/src/gen.zig:2097`). JF7, after JD1 [plan] | Joy |
| Recursive views, several roots | Ordinary functions and lists | No recursive snippet (RENDER), one root | Joy |
| Lists and keys | Any list expression; `Html.keyed` is optional | A path or `.keep_if`, a required key, `select=`, `window=`. A `sort_with` source is EACH SOURCE (K3, TB5 [plan]) | Boink for keys and windows, Joy for computed sources |
| Two-way binding | None | `bind:` | Boink, less the faults of 5.5 |
| Update cost | The whole view and a diff. `lazy` takes its inputs by hand: a lambda at the call site never matches, and a mapped `lazy` never skips (`joy-html:package/Html.roc:43-71`) | Static read and write sets, no annotation in templates | Boink |
| Types and errors | Roc's own | Roc's, mapped to the `.boink` line, plus the target schema | Equal; Joy needs no map |
| Raw HTML | None | None (`{@html}` "later", `docs/TEMPLATES_DESIGN.md:179`) | Equal |
| Async | Effects return messages | `{#await}`, direct-style tasks, cancellation by block and key | Boink |
| Custom effects | A Roc half and a JS half with one id; the build checks each id in the wasm against the JavaScript (`joy:cli/CustomEffects.roc:5-20`) | Ports by name; the build does not check the JavaScript side | Joy; no row |
| Hot reload | A rebuilt module replays the recorded messages (`joy:www/hot.js`, 1,476 lines) | A markup edit needs no build and keeps the model | Different. Replay needs messages as data; handlers `s -> s` are closures (`docs/DEV-MODEL-KEEP.md` 4.3) |
| Animation, native targets | Web only | FLIP and transitions; web, Blitz, DVUI (frozen), macOS (in work) | Boink |
| Editor tools | Roc's formatter and tools | `boink lsp`, a grammar; no formatter for `.boink` | Mixed |

The view that shows the difference (`joy:examples/templates/spa-pages/client/Page/Quote.roc`):

```roc
match quote {
	NotRequestedYet | Loading => p([], [text("Loading a quote")])
	Loaded(words) => figure([], [blockquote([], [text(words)]), element("figcaption", [], [text("Ron Swanson")])])
	Failed(reason) => p([class("problem")], [text(reason)])
}
```

`{#await}` covers this in Boink when a task is the source. For any other tag union a template needs one `{#if}` for each case and an extractor with a dummy default for each payload, and Roc does not find a missing case.

### 5.5 Events, forms, hydration and URLs

Joy's contract with the DOM is more complete than Boink's. The results in the Boink column that came from a browser are [measured]: nine cases on `628ae29` (check flavor, headless Chromium), run by the review and again by the manager; all nine reproduced. The rest, and the Joy column, is [source].

| Point | Joy 0.35.0 | Boink | Planned |
|---|---|---|---|
| `<select>` with options from a list | Pinned through its options (`joy:www/runtime.js:430-451`) | `bind:value` over `{#each}` options, model "b": shows "a" [measured] | JF1 |
| A handler refuses the input | The field is restored after the event, the caret kept (`:436`, `:596-600`, `:2305-2311`); test `joy:tests/check_controlled_input.mjs` | Field `abcde`, model `abc` [measured]. The engine writes only changed cells (`hostlib/engine/engine.zig:1101`) | JF1 |
| Radio | `checked` pinned over the group | `bind:value` gives the model "true"; the static render has two `value` attributes [measured]. `bind` in `packages/html/boink.zon` has no radio case | JF1 |
| IME | A composing field is not pinned (`joy:www/runtime.js:565`); `is_composing` in the key record | No `isComposing` in `platforms/web/www/runtime.js`. The Blitz host passes preedit and commit (`platforms/blitz/host/src/window.rs:250-256`) | JF1 |
| SSR of form controls | A textarea's value is its text (`joy-html:package/Html.roc:471`) | Before boot: textarea empty, select "a" with model "b" [measured] | JF1 |
| Input before hydration | Kept, and sent through the control's own handler (`joy:www/runtime.js:1065-1073`, `deliverTypedAhead` `:1925`) | The text of two `bind:` fields is erased, with `hydrated: true` and no error; a ticked box stays ticked and the model says no [measured] | JF3 |
| A hydration mismatch | Repaired in place (`joy:www/runtime.js:928-937`); its README lists two known issues with foreign nodes | The root is cleared and mounted again, with a warning | none |
| `stopPropagation` | `.stop_propagation()` on any handler (`joy-html:package/Attribute.roc:201`) | None: a click on a button in a `div` with a handler runs both [measured] | JF4 |
| `preventDefault` | `.prevent_default()` (`:216`); with a key filter only the listed keys | Always on submit, and in `Html.keyboard`; not on an element handler, so `<a href onclick>` loads the page [measured] | JF4 |
| Client-side links | `Navigation.on_link_click`; modified and middle clicks stay with the browser (`joy:www/runtime.js:2543-2553`) | None | JF4 |
| `javascript:` URL from the model | Refused by one rule on the server and the client, in `href`, `src`, `action`, `formaction`, `xlink:href` (`joy-html:package/Attribute.roc:684-703`, `joy:www/runtime.js:648-659`) | The script ran [measured]. `docs/RECIPES.md` leaves the check to the app | JF2 |
| Keys, document subscription | `Keyboard.on_down_keys_prevent_default` and its siblings | L3 has the same: `Html.keyboard(event, keys, prevent, k)` with a key filter, `preventDefault` and a `KeyEvent` of key, code, four modifiers and repeat (`packages/html/Html.roc:431-464`; web and desktop). Only `is_composing` is missing | none |
| Keys, document, in a template | Not applicable | `subs` in `packages/html/boink.zon` has no `key` kind, so there is no `<boink:key>`; a window subscription gets `e.key` only. A template can mount the L3 subscription with `{@render Mod.view}` at the root. The macOS schema has `<shortcut keys>` | none |
| Keys, element | `on_key(event, keys, f)` with the full record and a filter (`joy-html:package/Attribute.roc:611`) | The handler gets `e.key` as a `Str`, in templates and in L3 (`Html.on_key : (Str, s -> s) -> Attr(s)`, `packages/html/Html.roc:82`) | none |

Joy (the two forms of its `Attribute.roc` docs):

```roc
on_click(Ignored).stop_propagation()
on_key("keydown", ["Enter"], to_msg).prevent_default()
```

Boink (from the probe; both handlers run, and a template has no way to stop the first):

```html
<div id="backdrop" onclick={|_| open = Bool.False}><button id="in" onclick={|_| inside = inside + 1}>in</button></div>
```

| Found while writing this section | Label |
|---|---|
| JF2 names URL attributes. `Ctx.navigate!` gives its text to `location.assign` with no check (`packages/core/Ctx.roc:250-252`, `platforms/web/www/runtime.js:1314`), so a `javascript:` URL from data can run there too | [source]; not run |
| The render law did not find the form faults: it compares the DOM's HTML, not live properties. The reason "Same as the Joy virtual DOM" (`docs/BOINK_SIGNALS.md:874`) does not hold for 0.35.0 | [source] |

### 5.6 Verdicts

| Boink's choice is better | Joy's choice is better |
|---|---|
| Markup, `bind:`, static read and write sets with no `lazy` to place | `match`, children and recursion in a view |
| Writes in place, edit reports, windowed lists | Form controls, hydration of input, modifiers, link clicks, URL refusal |
| `{#await}`, tasks, cancellation | The element key record |
| Animation, four targets with checked vocabularies | The build check of custom effects |
| Language server, markup edits with no build | Releases, and a published jfb table |

Decisions (user, 2026-11-30, `docs/BOINK_CONSOLIDATE.md`): JF1 to JF5 and JF7 are in release 0.0.1, with the design JD1 before JF5 and JF7. The review skips message replay, `lazy`, one render for each bubbled event, `on_property`, `on_visible`, run-time tag names and (for now) recursive views. Keys are told apart in the handler body, not by an attribute: there is no `|key=` modifier. Modifiers such as `|prevent` are fine. `<boink:key>` is an idea only, not planned.

### 5.7 Method

| Field | Content |
|---|---|
| Framework and version | joy `feab8c2` (0.35.0), joy-html `736ee7b` (0.18.0); looked at: joy-carousel 0.8.0, joy-cli-platform 0.1.0, joy-todomvc `02a8b0b` (on Joy 0.34) |
| Date | 2026-11-30 |
| Conditions | Boink `628ae29`, boink 0.17.0, check flavor, headless Chromium |
| Method | Joy: read (source and tests), not run. Boink: nine browser cases and five compile rejections, run by the review; the browser cases run again by the manager. For this text the cited sources of both sides were read again, and nothing was run |
| Not established | Joy's sizes at 0.35.0; refused input and IME on Blitz, DVUI and macOS; whether live DVUI and macOS events bubble; the byte cost of the planned rows |
| Source | `.tmp/joy-research/` (the report, the clones, the probe; not kept) |

## 6. Elm

Read, not run.

| Topic | Elm | Boink | Source |
|---|---|---|---|
| Update | Re-render and diff | Precompiled hole tracking, no diff | `README.md:199-204` |
| Messages | A `Msg` type and `update` | No `Msg`, no `update`; handlers are continuations `s -> s` | `README.md:10` |
| Why Elm did not track holes | Purity and lenses (in Haskell's Shpadoinkle) were there, but with a virtual DOM and no names for places | Labels on places let the compiler match reads and writes | `README.md:229`, `:233` |
| Replay in dev mode | Possible: a `Msg` is data | Not possible without giving up `s -> s`: handlers are closures placed by their position in the view, which an edit moves. Dev mode keeps the model through a codec instead | `docs/DEV-MODEL-KEEP.md:124-133` |
| Actions as data | The normal form | Used only for edit reports of a list's structure, where it pays | `docs/BOINK_WRITES.md:239` |
| Code shape | `view` and `update` as two functions | All hole bodies in one `match` and all handler bodies in another halves the cost of each hole | `docs/BOINK_LAYERS_AND_TEMPLATES.md:25` |
| Subscriptions for host data | `Browser.Events` (`onResize`); no media query subscription (apps use flags and ports) | Taken: a `Sub` whose handler maps typed data to the model (`Html.on_scheme`) | `docs/COLOR_SCHEME_DESIGN.md:59` |

## 7. Vue 3

What was compared: shared state, read only (`docs/BOINK_SHARED_STATE.md:12-68`). The goal: state that many components read and write, declared once, not passed down the tree, as Vue 3 composables (`useAuth()`). Boink's answer, release 0.0.1 (2026-11-19): a `shared` field of the one model, and composables as Roc type modules typed on an open record (`In(q, r)`).

| Part of a composable | Boink | Vue 3 |
|---|---|---|
| State type | `State : {...}` and `init` | `ref(...)` in `useAuth` |
| Reads | `In(q, r) -> X` | `computed` |
| Actions | `..., In(q, r) -> In(q, r)` | Functions that set refs |
| Views | `{} -> View(In(q, r))` | A component that calls `useAuth()` |
| Effects | `In(q, r), Ctx(In(q, r)) => In(q, r)` | `async` functions |

A write that reaches an `each_with` list refreshes all its items (C2). The mount forms were renamed in W6 (`scope("l|shared", focus(local.with_shared(sh), v))`).

## 8. roux (with rocstache)

roux `e147f21` with its template engine rocstache `ec1d555`, read, not run, 2026-11-22 (`docs/TEMPLATES_DESIGN.md:641-645`).

| They have | Boink's answer | Status |
|---|---|---|
| A markup edit reaches the browser with no build, and the app keeps its state (templates are bytecode beside the executable) | `boink dev`: level 2 markup edits with no build, the model kept. An L3 edit is a build, as an edit to a roux hole's Roc | D1, D2 built (2026-11-24); median 48 ms save to paint |
| A language server and a tree-sitter grammar | `boink lsp`, grammar, Zed extension | L1 to L3 built (2026-11-23) |
| Path holes with no Roc call: the host reads the field at its offset (`roc glue` layouts) | Not taken: the host does not know the model layout, and a lens writes a list in place, so a pointer compare does not see a change. A later probe for scalar fields | `docs/TEMPLATES_DESIGN.md:873-880`, `docs/BOINK_WRITES.md:619` |
| The input type inferred from the tags and written to a file in git | Not taken: a `.boink` names its model type | same |
| Fragments rendered alone for a server patch | Not taken: no server-driven updates; static render and hydration stay | same |
| Model kept by a copy of its layout identity from `roc glue` | Considered for dev mode; ties the dev host to the compiler's layout | `docs/TEMPLATES_DESIGN.md` 12.1 |
| No animation | Boink has CSS-engine animation | `docs/ANIMATION_DESIGN.md:49` |

## 9. Terrocotta

Terrocotta (`github.com/obust/terrocotta`) at `d497a06` (0.3.0, 2026-11-18): a Roc package for native UI on `roc-ray` (raylib), Elm MVU in immediate mode with a Clay layout port. Two reads, nothing run: the tooling comparison of 2026-11-22 (`docs/TEMPLATES_DESIGN.md:641-645`) and the desktop comparison of 2026-11-19, revised 2026-11-26 (`docs/gpu/comparison-terracotta-roc-gui.md`).

| Point | Terrocotta | Boink | Source |
|---|---|---|---|
| Model | `Msg`, a four-argument `update!`, `view`, `configure`, `Program.new`; a parent intercepts a child's `Msg` (the todos `Delete` case) | Continuations and lenses; an item never knows its index | gpu comparison 1, 2.2 |
| Per-event work | Everything, every frame: `update!`, layout clear, `view`, `Element.map` over child trees, an event table, layout solve. Burns CPU when idle | Only the holes whose read set meets the write set; no rebuild, no diff | gpu comparison 6 |
| Effects | No managed effects, subscriptions, timers or cancellation; frame ticks from `OnInput` | Direct-style tasks with structured scopes and cancellation; task writers designed | gpu comparison 2.4 |
| Testing | Pure `update` in `expect` (about 80 tests in its IDE example); no UI-driving harness | `TestHost` with the render law; `.scm` specs | gpu comparison 5 |
| Benchmarks | A committed limit of allocation calls and bytes per benchmark fails a run; time does not | Taken: `stat_allocs`, `tests/e2e/alloc_limits.txt` (2026-11-22) | `docs/TEMPLATES_DESIGN.md:645` |
| Styling | A typed style builder, hover-aware style functions, seed-colour themes | CSS and Tailwind on web and Blitz; positional props in the frozen `Dvui` | gpu comparison 7 |
| Concepts for a real app | About 8 | About 9 (templates), 11 (L3) | gpu comparison 8, R |
| Compiler | Pinned to `f25da45`; one workaround | Pinned to `f25da45` since (`perf/sizes.tsv` header) | gpu comparison 9 |

Verdicts against Terrocotta (revised 2026-11-26; the Terrocotta column is as of `d497a06`): better on programming model, boilerplate, effects (design and running), testability, platform reach and reactivity; on par on Roc idiom fit and, for templates, learning curve [inferred]; worse on styling and widgets (no canvas or floating layer) and maturity; type safety worse for L3 `Dvui`, not compared again for templates.

## 10. roc-gui

roc-gui (`github.com/lukewilliamboswell/roc-gui`) at `1281c0f` (0.1.0, 2026-11-11): a Roc platform with a Rust host on GPUI, Linux Wayland and macOS. Compared 2026-11-19 against Boink's desktop plan (read, not built or run, no benchmarks); revised 2026-11-26 for the Boink side only (`docs/gpu/comparison-terracotta-roc-gui.md`, section R). The roc-gui column is as of `1281c0f`.

### 10.1 Model and reactivity

| Point | roc-gui | Boink (2026-11-26) |
|---|---|---|
| Handlers | No `Msg`. A handler returns an `Action(state)` (`none`, `update`, `task`, `keyed_task`, `cancel`, `delegate`) | No `Msg`. A handler is a pure `s -> s` |
| Components | `Gui.translate(render, get, set)` boundaries, `translate_with` (key, memo), `keyed_col` | A `View(a)` lifted by a lens: `focus`, `each`, `each_sel`; label scopes |
| Lenses | Get/set: copies when a handler captures the render-time state (its own `Action.roc:6-14` warns) | `over` lenses write in place: 0.00 s against 1.79 s for get/set on 20,000 writes to a 100,000-element list (`docs/BOINK_SIGNALS.md:279-288`) |
| Per-event work | The originating boundary's `render` re-runs; nodes outside retained subtrees get fresh ids; flat apps re-render everything | Precompiled hole tracking: only the holes whose read set meets the write set; no tree rebuilt or diffed |
| Opt-in precision | `memo` comparators, an app-owned correctness contract | Templates: exact labels from `boink`, no promise. L3: `Html.scope` and `.writes` are promises, read by `boink check` (L1, L2) and checked by the check host. The 2026-11-19 write modes (`on_*_at`, `on_*_shape`, `.quiet()`) are gone (W6), and the gates are gone (C3) |
| Derived values | n.c. | `computed`: engine part built (K1, `5eec6e2`); `View.computed` and `Html.computed` pending (K2) |
| Child to parent | `delegate` and `on_delegate`: a child proposes, the parent accepts, rewrites or rejects | None; a child writes what its lens reaches. A `focus_with_policy` hook was proposed (fix 6.2), not built |

### 10.2 Effects

| Point | roc-gui | Boink (2026-11-26) |
|---|---|---|
| Shape | `{ pending, run, resolve }`; multi-step flows are `resolve` hops; a periodic sampler re-issues itself with a hand-made generation guard | Direct-style tasks with `?` on `Try({}, [Canceled, ..e])`, `while` loops, `sleep!`, `when!`, `defer!` |
| Write sets | The `resolve` result | Built: a task gets `Io(s)` and writes with `io.write!(f)`; at the root that write is "all". Decided, not built (`docs/BOINK_TASK_WRITES.md:814-821`): a task gets `io : Io({})` for effects and one opaque `Writer(T)` per place it writes; in a template `ctx.at(p1, p2, ...)` makes each writer's lens and labels from one path list, so each write wakes only the readers of its place; a node whose task has writers gets an empty own set (8 hole calls per search run against 77 for one `Io(Model)` task) |
| Concurrency | Several independent tasks; no `all`, `race` or `timeout` | `Task.all!`, `race!`, `timeout!`, `scope!`, `spawn!` (run on DVUI) |
| Cancellation | By owner boundary, `keyed_task`, `cancel`; HTTP not aborted | By owner, key or data; aborts in-flight HTTP; `<boink:effect key=>` [plan] and `{#await}` [plan] cancel on a new key |
| Resources | Files, watch, SQLite, process and PTY, clipboard, audio, HID, system monitor; TCP only | HTTP(S), timers, stdio, WebSockets, files, clipboard (fewer) |
| Capabilities | An unforgeable `Access` given to `init`, plus host flags | None |

### 10.3 Testing, safety, breadth

| Point | roc-gui | Boink (2026-11-26) |
|---|---|---|
| Tests | Every app binary has a headless S-expression spec runner and a real-window runner; fixture servers, `(await-task)`, accessibility locators, work counters | `.scm` specs (the roc-signals format) as the one UI test format: native runner on `TestHost` with effect steps, web runner on `roc-playwright` (SP0 to SP2c built); desktop and DVUI runners open (SP3). Render law and hole call counts as spec steps |
| Props | A closed props record per widget, `??` defaults: a wrong prop is a compile error | Templates check elements and attributes against a schema per target; typed values go through Roc encoders (A+), so a wrong value is a `roc check` error at the `.boink` line. The frozen L3 `Dvui` package still accepts an attribute on the wrong widget |
| Widgets | Rich: dialog, popover, tabs, split, virtual rows, canvas, drop target; a semantic `label` on every control | Desktop: HTML elements with CSS on Blitz [inferred]; DVUI's set is smaller and frozen |
| Reach | Desktop only | Web and desktop from one core; macOS in work |
| Concepts for a real app | About 12 | About 9 (templates), 11 (L3); about 20 on 2026-11-19, many of them now gone |

### 10.4 Verdicts

Revised 2026-11-26. Rows marked [inferred] are judgements on the revised Boink side against the 2026-11-19 roc-gui column.

| Aspect | Boink against roc-gui |
|---|---|
| Programming model, composition, shared state | On par: in-place lenses, composables, `each_sel`; no `delegate` |
| Boilerplate and readability | On par (Boink shorter, roc-gui more explicit) |
| Type safety of props and events | Worse for L3 `Dvui`; templates now typed per target, not compared again |
| Effects and concurrency, design | Better: direct style, structured scopes, cancellation by data, combinators, HTTP abort, per-place write sets [plan] |
| Effects and concurrency, running | On par [inferred]: DVUI runs them; roc-gui's resource breadth is larger |
| Testability without a host | On par [inferred]: `.scm` specs with native and web runners; roc-gui's runner also drives a real window |
| Styling, widgets | Worse (much smaller widget set on DVUI) |
| Platform reach | Better for web, worse for desktop OSes |
| Reactivity guarantees | Better: holes against boundary re-render with fresh nodes; the write-mode pitfall is gone |
| Learning curve | Better for templates [inferred]; L3 on par |
| Roc idiom fit | On par (`?` and `=>` better; props as records worse) |
| Maturity and risk | Worse: more compiler exposure; Blitz desktop in development |

roc-gui is the closest competitor in philosophy: continuations and lenses, no `Msg`, the same bet made independently.

## 11. roc-native-macos

Source: `docs/TEMPLATE_TARGETS.md:65-131` (read of `15f3a0e`, 2026-11-24). roc-native-macos runs the roc-signals engine on retained AppKit views: 22 `ui-*` elements, NSStackView and Auto Layout with a frame fast path, NSTableView lists with lazy rows and windowing, workers with their own heaps, `.tbd` stubs so an app links on any system, UPL 1.0.

| Step of one turn | roc-native-macos | Boink on macOS [plan] |
|---|---|---|
| Event in | AppKit action, `Host.dispatch`, a binary payload per kind | AppKit action, `boink_engine_dispatch(block, handler, Str)` |
| Crossings | 1 (Swift to Roc) | Swift to Zig, Zig to Roc (handler), 1 native call per hole called again |
| Diff | Pushed signals; an attribute is written only when its text changes | Static read and write sets; changed cells written; keyed LIS; edit reports |
| Batch to Swift | Bytes copied into `[UInt8]`, read byte by byte | Fixed 36-byte records and an arena, no copy |
| Apply | A switch over 31 codes, dirty marks, one sync | The same sync; 11 codes |
| Retained trees beside AppKit | 2 | 2 [inferred] |

| Boink gives | roc-native-macos gives |
|---|---|
| `.boink` templates, A+ typed attributes, the `boink check` line map, LSP, dev mode | Worker instances with crash containment |
| Sets and labels (hole calls -23 % to -39 %), edit reports | Handlers that return their writes |
| Allocation gates, render law, debug check | Keymaps with prevent and document handlers |
| One engine and core for web, desktop, DVUI, macOS | HTTP, files, storage, `.tbd` linking, working now |
| A small hand-written C header, no Roc glue in Swift | A working windowed list (`bench/rows`, flat to 1,000,000 rows) |

Verdict: Boink on AppKit is a valid alternative with conditions C1 to C6 (lazy views, handle ranges for rows, a table form of `each_window`, new keys, ON folded into CLONE, skipped equal writes). User decisions (2026-11-24, `docs/TEMPLATE_TARGETS.md:133-150`): dissect upstream into this repository, with the Boink core and engine in place of roc-signals (D3); `boink` emitting roc-signals code is rejected (E); each target has its own element vocabulary (D1). T10, the import of the views from `1b4142f`, is built (`85b8dbe`).

## 12. Shpadoinkle (Haskell)

Boink implements the Shpadoinkle model (`shpadoinkle.org/concepts`) in Roc; the architecture keeps its name (`docs/BOINK_RENAME.md:35`). What it takes (`docs/BOINK_SIGNALS.md:7-18`):

| Shpadoinkle idea | Boink requirement |
|---|---|
| The view is a pure function of one model | No component state, no `Msg` type |
| A handler is a continuation | A state transformer `s -> s`, also for async replies |
| Components compose through lenses | `liftC`; in Boink `focus` and `each` |
| Backends are polymorphic | One view value; static HTML, the browser and tests interpret it |

What Boink adds: updates as fine-grained as Solid and Svelte 5, with no view re-run and no tree diff. Shpadoinkle had purity and lenses but used a virtual DOM and did not name places (`README.md:229`). No performance comparison with the Haskell library is recorded.

## 13. Kite

Kite (`github.com/grayrest/kite`, "A native GUI platform for Roc") is a Roc platform with a Rust host: one boxed model, a view function, a Clay layout port, wgpu drawing and winit windows. Native has no DOM and no CSS; a second host (`host-dom`) runs the same app contract in a browser with DOM and CSS. It was called roc-solid until 2026-11-22.

Status: report, 2026-11-30. Kite at `05bd02e` (2026-11-23, the head of `main`), Boink at `36d0aee`. Kite was read, not built or run. Every Kite number is Kite's own, with its source, except the counts marked [measured]. No time or size in this section compares the two.

### 13.1 Summary

| Area | Boink | Kite | Ahead | Why |
|---|---|---|---|---|
| Model and handlers | One model, `s -> s`, no `Msg` | One model, `model, Event -> model`, no `Msg` | Equal | The README says "the Elm Architecture", but the code has no `Msg` and no `update` (13.3) |
| Update cost | Only the holes whose read set meets the write set | The whole view, flatten and layout on each rebuilt frame; on web a diff instead of the layout | Boink by design; no common run | 13.4 |
| View language | Markup, or L3 values built once | Plain Roc over the model: any `match`, list or function | Kite for expression, Boink for markup and precision | 13.5 |
| Composition | Lenses (modify-shaped) | `Ui.mount(view, get, set)` | Boink | 13.4 |
| Types | A schema per target; typed values through encoders on native targets | Typed style tokens, `Role`, `Id` from a registry | Mixed | 13.5 |
| Form values, IME, URLs | Gaps of 5.5 (JF1, JF2) | Values asserted on each frame, not while composing; an allow list of schemes | Kite | 13.6 |
| Async | Direct-style tasks, `{#await}`, cancellation | Commands as data, a route key, superseded answers dropped | Boink | 13.7 |
| SSR, hydration | Static render, hydration | No renderer; a "sync frame" that can adopt nodes | Boink | 13.8 |
| Native | Blitz (CSS), DVUI (frozen), macOS (in work) | Own renderer, fifteen widgets and a data grid; Android e-ink | Kite for widgets; Boink for CSS and the accessibility bridge | 13.8 |
| Dev loop | `boink dev`: markup edits with no build, model kept | `roc main.roc` hot reload, native only | Boink for markup | 13.9 |
| Testing | `.scm` specs on several hosts, render law, hole counts, allocation gates | Headless gates per feature, an ARIA table, roc-signals scripts | Mixed | 13.9 |
| Maturity | No release tag, no outside users | No release tag, one author, who reports about two dozen own apps in daily use | Kite in use, Boink in CI | 13.2 |

### 13.2 What it is, and its maturity

| Point | Kite | Source |
|---|---|---|
| Licence | MIT | `kite:LICENSE` |
| History | 1,379 commits by one author, 2026-07-18 to 2026-11-23; public since 2026-11-23 | [measured] `git log`; GitHub API |
| Releases | No tag, no release, no CI file. "Pre-release", "publicly available for feedback", "nobody's using it to make money" | [measured]; `kite:README.md` |
| Size | 200,457 lines of Rust under `crates/`, 24,378 lines of Roc in the platform, 10,779 in four apps (a RealWorld client, a notes viewer, a SQL browser, an animation demo) | [measured] with `wc`; gates and comments included |
| Toolchain | Roc 0.1-rc1 and Rust 1.98.1 in the README; the last commits migrate to Roc `f20c86`. Built with the author's own tool, trantor | `kite:README.md`, `git log` |
| Operating systems | Developed on macOS; code for Linux, Windows and Android exists; the README names no supported system | [inferred] |
| Dependencies | A git branch of Vello (the `vello` feature), vendored `hayro`, a git submodule for Markdown | `kite:Cargo.toml`, `kite:.gitmodules` |

Its history is a result in itself. Kite v1 was a signals platform (Solid semantics: a component runs once, slots are bound to signals). It was frozen on 2026-09-23 and deleted on 2026-11-23 (commit `9795a0c`, 16,160 lines), in favour of the immediate-mode platform.

| Finding of Kite's design logs | What it says for Boink |
|---|---|
| An immediate view over a host-owned cell store costs O(all state) per event, because the view reads the whole model; "the only way below O(N) is lazy/fine-grained reads, which IS reactivity" (`kite:notes/2026-07-24-immediate-mode-design-log.md`, round 3) | It agrees with Boink's premise. Kite's way out was one boxed Roc model, as Boink has, and to pay for the view |
| The todo on signals needed 14 framework imports; now "the tree and the attrs" (`kite:examples/im-todo/main.roc:24-27`) | What Kite left was the API size of signals. `boink` hides Boink's labels in templates; hand-written L3 still shows them (2.4.4) |
| Layout was about 69 % of the frame at 50,000 nodes and 75 % at 7 (`kite:notes/2026-07-28-state-and-write-path-design-log.md`) | A limit on Boink's claims: where layout is most of the frame, fine-grained holes save the smaller part. It says nothing about web, where the browser does the layout |

### 13.3 Writing an app

The Kite todo is 148 lines with comments. The row and one handler (`kite:examples/im-todo/main.roc:93-114`):

```roc
row_view : Todo -> View(Model)
row_view = |todo|
    View.row({})
        .id(todo_id(todo))
        .append(View.button({}).on_click(toggle(todo.id)).label(if todo.done { "[x]" } else { "[ ]" }))
        .append(View.text(todo.label))
        .append(View.button({}).on_click(remove(todo.id)).label("x"))

toggle : U32 -> (Model, Event -> Model)
toggle = |key| |model, _event| {
    ..model,
    todos: List.map(model.todos, |t| if t.id == key { { ..t, done: !t.done } } else { t }),
}
```

The Boink row (`examples/todomvc_tpl/TodoMvc.boink:40-46`, the edit field left out):

```html
{#each todos.keep_if(|t| visible(filter, t)) as todo (todo.id)}
	<li animate:flip class:completed={todo.done} class:editing={todo.editing}>
		<div class="view">
			<input class="toggle" type="checkbox" bind:checked={todo.done} />
			<label ondblclick={|_| todo = { ..todo, editing: Bool.True, draft: todo.title }}>{todo.title}</label>
			<button class="destroy" onclick={|_| drop(todo)}></button>
		</div>
	</li>
{/each}
```

| Point | Kite | Boink |
|---|---|---|
| An item handler | Captures the key and searches the list when it fires: O(n) for each click | Writes the item through its lens |
| The root | The app writes 15 fields by hand: `windows`, `names`, `init`, and a `view` record with `tree`, `handlers`, `scenes`, `maps`, `markers`, `marker_art`, `names`, `router`, `cmds_of`, `clear_cmds`, `on_key`, `observe` (`kite:examples/im-todo/main.roc:56-75`) | `init!` and markup |
| Rules for speed | "Name every hot collection so it sorts after every scalar your handlers write", or the write copies the list; a function that writes must be boxed and return the model directly (`kite:notes/2026-07-28-state-and-write-path-design-log.md`, Q4, Q7) | None in templates. L3: labels (2.4.4), modify lenses |

### 13.4 Update cost and composition

| Point | Kite | Boink |
|---|---|---|
| One frame, native | `view()`, flatten, Clay layout, commands, paint; no diff, no retained scene (`kite:crates/host-im/src/window/mod.rs`) | Holes called again, changed cells written, then Blitz's style and layout |
| One frame, web | `view()`, flatten, a diff of two flat arrays, a patch (`kite:crates/host-dom/src/recon.rs`) | Holes called again, changed cells written; no tree built or diffed |
| Hover | A restyle in the host, no Roc call. The view runs only for an element that opted in (`hover_reactive`) | CSS on web and Blitz |
| Nested state | `Ui.mount` wraps each handler, `set(model, h(get(model), ev))` (`kite:crates/host-im/roc/Ui.roc:149`), O(nodes x depth) for each rebuild. The parent still holds the part when `h` writes it, so a list in it is copied [inferred; not measured on Kite] | `over` lenses, lifted once. Get/set was 1.79 s against 0.00 s for 20,000 writes to a 100,000-element list (`docs/BOINK_SIGNALS.md:279-288`) |
| Long lists | `Ui.virtual` builds the window only; row extents are estimated and then measured; columns and a wrapping plane too | `window=` with a fixed row height; rows only |
| A one-row write in 10,000 rows | 56 B at `--opt=size` and `speed`, 80,064 B at `dev` [source: the same log, Q8] | Gated: `tests/e2e/copies_test.roc` (below 4 KB), `tests/e2e/alloc_limits.txt` |
| Compile cost | `Ui.mount` of a real widget: 12 call sites 9.1 s and 911 MB. Before a local compiler patch, 3 sites passed 15.1 GB and were killed [source: `kite:notes/2026-08-13-mount-cost-remeasured.md`] | Not measured on this shape |
| Run time | The view of 607 nodes and 202 handlers 0.45 ms; a view with 4,000 handlers 32.70 ms, then 3.11 ms after a quadratic append was fixed; 2,000 cards with 18,000 animations 16.54 ms of a 16.67 ms frame [source: the same log; `kite:notes/2026-08-15-colorhunt-design-log.md`] | 2.7, 5.2 |

Both sides need care. Kite's numbers are from one machine, and its log keeps the ones that were wrong. Boink's gates count hole calls and allocations, not frame time, and no large native Boink app is recorded here.

Two Kite findings hold for any Roc host: a host must hand the model to a handler and take it back (a lent model has two references, so each write copies), and an allocation gate must count bytes, since a copy of 80 KB is also one allocation. Boink has both (`docs/BOINK_SIGNALS.md:517`; `tests/e2e/alloc_limits.txt` has calls and bytes).

### 13.5 View language, types, identity, components

| Point | Kite | Boink |
|---|---|---|
| View language | Method chains, `View.col({}).style(St.pad(All, 16).gap(12)).append(...)` | Markup, or L3 |
| `match`, children, recursion | Plain Roc | `{#match}` JF5 and children JF7 are [plan]; no recursive snippet |
| Styles | Typed tokens with variants (hover, reduced motion), transitions, springs, presence; one resolver feeds Clay and a CSS emitter | CSS and Tailwind (web, Blitz) |
| Identity | `Id.of(names, "row", 42)`: the name must be in the app's registry. A literal that is not there crashes at `roc check` by constant folding, so the typo does not ship (`kite:crates/host-im/roc/Id.roc:346-372`) | Element ids are strings. `Ctx.focus!` takes a selector, "Nothing when none matches" (`packages/core/Ctx.roc:274-279`), so a typo is silent |
| Keys | By `.id`, optional; `Ui.virtual` requires a key function; other nodes go by position | Required in `{#each}`; the debug check reports duplicates |
| Accessibility types | `Role`, with 24 constructors and state methods. A role with a state that WAI-ARIA forbids stops the frame at run time (`kite:tests/integration/im-conform/bad.roc`) | HTML's elements; no ARIA check in `boink` or in the HTML schema |
| Components | Fifteen widgets in the platform, no Dialog. A package cannot import the platform, so it cannot build a `View`; passing the functions in was probed and dropped (`kite:notes/2026-08-12-widget-system-design-log.md`, Q1 to Q6) | `packages/ui` (L3, with dialogs), template components; a package can export a `View` |
| Data grid | Sort, filter, resize, pinned columns, tree rows, cell edit; designed for about 30 columns and 100,000 rows; the demos have 134 and 60 rows | TB (`docs/BOINK_TABLES.md`) is the data side; no grid widget |

### 13.6 Events, forms, focus

| Point | Kite | Boink |
|---|---|---|
| Event data | One tag union with records: `Click({ x, y, clicks, mods })`, `Wheel`, `Dragged`, `Context`, `Typed(Str)`, `FocusMove({ to, cause })` (`kite:crates/host-im/roc/Event.roc:93-505`). One handler slot for an element; the handler matches and ignores the rest | A `Str` for element handlers; records for document keys and files |
| Controlled field, web | `SetProp` goes out on each frame, not diffed, and writes only where the live value differs (`kite:crates/host-dom/src/recon.rs:696-702`, `js/applier.mjs:468-478`) | Written only when the cell changed: a refused input stays (5.5, JF1) |
| IME | Web: no write while composing, the text delivered at `compositionend`, keys of a composition ignored (`applier.mjs:1082`, `:1164-1175`). Native: preedit through winit | Web: no handling (JF1). Blitz: preedit and commit |
| URLs | One allow list (`http`, `https`, `mailto`, `tel`), with the scheme parsed as a browser does, for links and for `Cmd.Navigate`. A refused link has no `href` and is reported (`kite:crates/host-dom/src/url.rs:10-53`, `host.rs:552-556`). Native links have their own list | None (JF2); `Ctx.navigate!` is not in that row (5.5) |
| Focus | Host-owned names; one tab order function for both hosts; a move is announced before it happens, and the app can replace it | The browser's and Blitz's own order; `Ctx.focus!` after an update |
| Text editing | Undo for each field, which an element can take over (`View.on_undo`); rich text with editable spans | Web: the browser's. Desktop: no undo found in our host source or Blitz patches [source; not run] |
| Controls | Drawn (native) or elements with ARIA (web); no native `<select>` | HTML's own controls on web and Blitz |

### 13.7 Async

| Point | Kite | Boink |
|---|---|---|
| Shape | A handler puts `Cmd` values in the model; the host drains them (`cmds_of`, `clear_cmds`) and answers through one `router(key, request, model, event)` | Direct-style tasks, `{#await}`, `<boink:effect key=>` |
| Superseding | `Net.Replace(key, request)` drops the older answer, `Net.Send` keeps all (`kite:platform/interfaces/net/Net.roc`) | A new key cancels the task and its HTTP request |
| Several steps | One route key for each step; no continuation crosses | `Task.all!`, `race!`, `timeout!`, scopes |
| Services | HTTP, audio, SQL, documents, processes, files under one root. Each is a crate that a world file wires, so an app links only what it names | HTTP, timers, files, WebSockets, clipboard, processes; all in the host |
| Missing, by its own census | WebSockets, file dialogs, clipboard read, notifications, tray, bundles (`kite:notes/2026-09-30-tauri-gap-census.md`) | n.c. |

### 13.8 Targets, SSR and accessibility

| Point | Kite | Boink |
|---|---|---|
| Native | winit windows, declared as a function of the model, with a close veto; Android e-ink with pen input | Blitz with several windows; DVUI; macOS in work |
| Web | `host-dom`: the browser's layout, hover and breakpoints in CSS. Images, a worker and float flips are open (`kite:crates/host-dom/src/lib.rs`) | The main target |
| One vocabulary | `View` and `St` for native and web (an app names one platform, so it has an entry file for each); pixel parity is not a goal | HTML for web and Blitz; DVUI and macOS have their own (user decision D1) |
| SSR | None. A comment says "a server-rendered page plus this IS hydration", but no server renderer exists. Adoption is by a pre-order number in `data-n` and the tag; on drift it creates nodes | `Html.render` and hydration, with the gaps of 5.5 (JF3) |
| A trap on web | A fresh instance adopts the page; the model is lost; after a budget of restarts, `onFatal` (`kite:crates/host-dom/js/applier.mjs:182-220`) | The error is thrown again and the instance stays in use (`platforms/web/www/runtime.js`, `guarded`) |
| Accessibility, web | Roles and 22 `aria-*` attributes [source: `kite:notes/2026-08-18-platform-gap-census.md`] | HTML's |
| Accessibility, native | None: no AccessKit in `Cargo.lock`; its own census ranks it in tier 1, and only tests read the semantic tree | AccessKit on Blitz and DVUI, with AT-SPI tests (`tests/blitz/a11y`, `tests/dvui/a11y`) |

### 13.9 Dev loop and tests

| Point | Kite | Boink |
|---|---|---|
| Dev loop | `roc main.roc`: the compiler swaps code in the running process. The host wakes each 250 ms and reads the compiler's generation counter, since an idle loop calls no Roc (`kite:crates/host-im/src/hotreload.rs`); it depends on an unversioned internal layout. No web reload that keeps the model | `boink dev`: markup edits with no build, the model kept (web, desktop); a Roc edit is a build |
| Seeing why | `--journal`: for each event its cause and the changes of the model, with paths and values, from a capture by the derived encoder (`kite:crates/host-im/src/journal.rs`). 0.26 ms for each event in its RealWorld app, 6.8 to 10.2 ms for a large model [source] | `boink explain` (static sets), counts of hole calls, reactivity counters in specs. No log of what a handler changed in the model |
| Gates | 168 recipes in one list (`kite:Justfile:101-110`), each an app with a probe in the host. Its notes record seven gates that could not fail, and the rules that followed (`kite:notes/2026-07-28-standing-hazards.md`) | Goldens, a mutant for each fix, the render law, specs on several hosts |
| UI scripts | The roc-signals script format, 20 of its 56 commands, on the real engine without a window. Its main script is roc-signals' Conduit and is not in the repository | `.scm` specs, also from roc-signals; native, web, desktop and DVUI runners |
| Accessibility tests | Each widget against WAI-ARIA, each state in a pair, references that must resolve (`kite:crates/host-im/src/gconform.rs`) | AT-SPI trees of desktop apps |
| CI | None in the repository | `scripts/ci.sh`; macOS CI |

### 13.10 What Boink could take from Kite

| # | Item | Do we lack it? | Rough cost |
|---|---|---|---|
| 1 | URL rule: check `navigate!` too, parse the scheme as the browser does, consider an allow list for links | Yes. JF2 is not built, has the scheme spellings, and does not name `navigate!` | Small, in JF2 |
| 2 | Form values: assert the live property, not only on a changed cell; no write while composing | Yes, planned (JF1). Joy restores the event's control; Kite writes every controlled value on each frame, which Boink should not take | In JF1 |
| 3 | A journal in check and dev builds: event, handler, write set, changed model paths with values | Yes. The derived encoder can give the capture [inferred]; nothing in release | Medium |
| 4 | Focus targets that the compiler checks: a `ctx.focus!("#id")` literal against the template's ids | Yes | Small |
| 5 | Static ARIA check: a role with a state it does not support, a reference to an id that the template does not have | Yes; the HTML vocabulary is open | Small to medium, boink only |
| 6 | Recovery from a trap on web: a restart with a budget, then `onFatal` | Yes. Hydration is the adopt step; the model is lost unless `keep` saved it | Medium |
| 7 | Undo in desktop text fields | Not found; run Blitz first | Small to check |
| 8 | Measured row heights and windowed columns | Yes: `window=` has a fixed height | Large, after TB. An idea only |

Skip: running the whole view for each event; get/set mounts; the root record that the app writes; commands in the model; an own renderer and layout in place of CSS; an own tab order in place of the browser's; widgets only in the platform; the poll of the compiler's reload counter.

### 13.11 Where each choice is better

| Boink | Kite |
|---|---|
| The work of an event is bounded by the sets, not by the view | No labels and no promises to keep: a view is a plain function and cannot be stale |
| CSS, and the same markup on web and Blitz | One vocabulary on every target |
| Async in direct style, with cancellation | More widgets, text editing and drawing on native |
| SSR and hydration | Rules for controlled input, IME and URLs on web |
| A native accessibility bridge; CI | Roles checked against WAI-ARIA |
| No field-order rule for speed | Daily use in real apps, by its author |

### 13.12 Method

| Field | Content |
|---|---|
| Framework and version | Kite, `github.com/grayrest/kite`, `05bd02ec625708a1323a2c4a32ae8076a16c7bd1` |
| Date | 2026-11-30 |
| Conditions | Boink `36d0aee`. Nothing of Kite was built or run |
| Method | Read: the README; the examples `im-counter` and `im-todo`; parts of the platform (`Ui`, `View`, `Event`, `Cmd`, `Env`, `Id`, `Window`, `Role`, `Grid`), of `host-im` (journal, hot reload, spec runner, settle, conformance gate) and of `host-dom` (applier, reconciler, URL rule); parts of about fifteen design notes and plans. Counted with `git log`, `wc` and `grep`. Most of the Rust was not read |
| Not established | Whether it builds and its gates pass, on Linux or anywhere; frame times and sizes today; how the web host behaves in a browser; trantor and the Markdown submodule (not cloned); the probe results (not all are in the repository) |
| Decisions | User, 2026-11-30: items 1, 2 and 4 to 7 of 13.10 are in release 0.0.1 (JF2, JF1, KT4 to KT7 in `docs/BOINK_CONSOLIDATE.md`). Item 8 is an idea, not planned. Item 3 is not planned |
| Source | A clone under `.tmp/kite-research/` (not kept) |

## 14. Stale and conflicting statements between sources

| Statement | Sources | Resolution |
|---|---|---|
| The roc-signals task sample used `Io(Model)`, `io.write!` and `writes="quote"` with `ctx.run!`; its summary called `writes=` a promise and a root reply "all" | `docs/BOINK_TASK_WRITES.md:814-821` (user, 2026-11-26) | Corrected in 2.1, 2.3, 2.4 |
| The L3 sample uses `Html.effect` with `Io(s)` | `docs/BOINK_TASK_WRITES.md:672-680` | Noted in 2.4.2; the L3 call is not designed yet |
| Template handlers used the implicit `event` | HP, boink 0.15.0 (`docs/TEMPLATES_DESIGN.md:216`) | All samples use `\|_\|` or `\|e\|` |
| RS engine "13k lines" against "about 15,400 lines" | `docs/BOINK_WRITES.md:661` (`Core.roc` at `e23f5c6`); 2.1 (all engine modules at `57a4137`) | Different scopes, not a conflict |
| RS specs "616 files" against "264 specs" | 2.5; `docs/BOINK_SPECS.md:31` | Whole repository against `examples/*/specs` |
| The jsbench numbers against Joy are given as `--opt=speed` with `?nocheck` | `docs/BOINK_SIGNALS.md:799`; `docs/BOINK_BENCHMARKS.md:29`: the check host, not the release host | Condition added in 5.2 and 2.7 |
| Boink sizes differ between docs | `docs/BOINK_SIGNALS.md` 7.2 (2026-10-12), 2.7 (`c4792ca`), `perf/sizes.tsv` (`1ae000e`) | Different dates, flavors and `--opt`; each is given with its conditions; `perf/sizes.tsv` is the current record |
| [plan] rows of the roc-signals review now built: K1, T10, L0 to L2, SP0 to SP2c, FZ1, BM0 and BM1 | `git log` | Status column in 2.9 |
| The roc-gui and Terrocotta comparison named write modes as Boink's worst pitfall and counted about 20 concepts | `docs/gpu/comparison-terracotta-roc-gui.md` (2026-11-19) | Revised there (section R, 2026-11-26) and in sections 9 and 10 |
| Section 5 described Joy 0.34 through a fork (`render`, a Zig host) | `joy:platform/main.roc:1-7`, `joy:host/host.rs` | Section 5 is against 0.35.0 (2026-11-30). 5.1 to 5.3 keep the fork's runs, with their dates |
| A property hole is not restored: "Same as the Joy virtual DOM" | `docs/BOINK_SIGNALS.md:874`; `joy:www/runtime.js:596-600` | Stale: Joy restores the control. JF1 replaces it (5.5) |
| "Not ported: pointer events, `stopPropagation`, ..." | `docs/BOINK_SIGNALS.md:877`; `pointerData` in `platforms/web/www/runtime.js` | Partly stale: pointer data exists. `stopPropagation` is JF4 |

## 15. Adding a comparison

Add the framework to the summary table of section 1 that fits it. If the comparison is in depth, give it its own section (Boink against that one framework), before section 14. Add a row to section 14 if it makes an older statement stale. Use this template:

| Field | Content |
|---|---|
| Framework and version | Name, repository, commit or release tag |
| Date | Date of the run or the read |
| Conditions | Boink commit, machine, browser and version, build flavor, `--opt`, compiler versions, runs and warmup (the `perf/` header of `docs/BOINK_BENCHMARKS.md` 4) |
| Method | Read, built or run; which sample app; which driver (for times, one driver for both sides) |
| Results | Numbers with units, right-aligned; each with a label ([measured], [source], [inferred]) |
| Decisions | What Boink takes or rejects, who decided, the date |
| Source | The doc and section with line numbers, and the files of the run (`perf/runs/`; `.tmp/` paths are not kept) |

Numbers that a script can make go in `perf/` (`scripts/perf-record.sh`), not by hand into a table here; this file then links the run file.
