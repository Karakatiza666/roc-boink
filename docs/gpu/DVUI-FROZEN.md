# The DVUI platform, frozen: what was left to do

Status: record, 2026-11-21. This page is historical: a DVUI release is now one URL bundle (docs/RELEASING.md), not the SDK archive named below.

Status, 2026-12-22: the freeze is lifted. DVUI is a full target in active work for 0.0.8 (decision D8, docs/TEMPLATE_TARGETS.md; the plan is docs/DVUI_PARITY_DESIGN.md). This page stays a record of the freeze of 2026-11-21.

The DVUI desktop platform was frozen from 2026-11-21 until 2026-12-22. It got bug fixes only, no new features.
The one exception was the template target work of `docs/TEMPLATE_TARGETS.md` section 3.4 (decision D2, step T8: `examples/dvui/`, the typed DVUI schema entries and their `Style` encoders). Nothing outside that scope changed.
Since 2026-11-26 that exception also covered E8, animation on DVUI, as a proof of the architecture (TEMPLATE_TARGETS 3.4).
The freeze named the Blitz platform (`platforms/blitz`) as its successor.
The DVUI platform stays a working target.

The code under the freeze:

- `platforms/dvui/`: the Roc platform and the Zig host (`host/`).
- `packages/dvui/`: the `Dvui` frontend (release name `boink-dvui`).
- `examples/dvui/`, `tests/dvui/`, `tests/unit/dvui/`: its examples and tests.
- `docs/dvui/`: its guide.
- The `dvui-*` steps of `build.zig` and `scripts/ci.sh`; `-Ddvui` fetches DVUI.

Until 2026-11-21 these paths were `platforms/desktop`, `examples/desktop`, `tests/desktop`,
`tests/unit/desktop` and `docs/desktop`, and the steps were `desktop-*`.
The design records in `docs/gpu/` and the older CHANGELOG entries keep the old names.

Nothing below is scheduled. Each item says where it was recorded.

## CSS (milestone M4)

Source: `styling-css.md` (status, section 8, section 10), DESIGN.md "CSS M2" and "CSS M3".
M1, M2 and M3 are done, and the CSS layout is the default. M4 was not started.

- `@keyframes` and `animation-*`. `animate-spin` and `animate-pulse` give a check line.
- Full `transition` on the motion system. Today `transition(ms)` eases colours and opacity only.
- `:has()`. It gives a check line.
- Gradients (`linear-gradient`, `radial-gradient`, `conic-gradient`).
- More than one visible shadow, shadow layers of different colours, inset shadows, rings beyond one layer.
- Transforms other than rotation on labels and icons.
- `::placeholder` and `::selection`. They match nothing.
- Per-side borders (`border-b-2`, `divide-y`), per-side border colours, dashed, dotted and double borders.
- Font weights other than 400 and 700. They are approximated, with a check line.
- `letter-spacing` (`tracking-*`), `word-spacing`, `text-transform` (`uppercase`), `text-shadow`.
- Inline layout: text runs that flow around boxes. Also `display: contents`, `display: table`, `order`,
  and baseline alignment of composite widgets.
- `overflow: hidden` clipping outside a scroll container.
- `backdrop-filter`, relative colours, `white-space: pre*`, `line-clamp-*`.
- Out of scope even for M4: `filter`, `mix-blend-mode`, `clip-path`, `mask`, shaped text and RTL,
  `float`, multi-column, `position: sticky` and `fixed`, generated content, `@container`.

## Tailwind visual gaps

Source: DESIGN.md "CSS M2" (deviations) and "CSS layout default" (the Chromium comparison).

- A text entry keeps DVUI's own padding. Tailwind's padding classes do not reach it.
- A checkbox keeps DVUI's own size.
- `cap_ratio` is one constant for every font face.
- The checked-in `tw.css` must be regenerated after a class change. `zig build tailwind-check` says when it is stale.

## Removals planned after the deprecation release

Source: CHANGELOG ("Deprecated" in Unreleased), DESIGN.md "CSS layout default".

- The typed look props: `bg`, `fg`, `pad*`, `radius`, `border`, `shadow`, `opacity`, `font_size`, `weight`,
  `italic`, `hover`/`pressed`/`focused`/`disabled`, `styled`, `styled_of`, `style_if`, and `Style`'s typed
  fields. They still work as inline declarations.
- The DVUI layout path: `Dvui.layout(Dvui)` and `BOINK_LAYOUT=dvui`. With it go the host's emulations
  (the `gap` margins, the `justify` spacers, `grid_cols` column sizing, `widgets3.flowJustify`).
- The `tests/dvui/goldens/dvui/` suite, the second `BOINK_LAYOUT=dvui` pass of `dvui-test-walk` and
  of the window suite, and `widgets-dvui.txt`.

These removals are optional. They are not parity items (docs/DVUI_PARITY_DESIGN.md section 3).

## Renderer (optional upgrade)

Source: `RENDERER-OPTIONS.md`. Nothing was scheduled; measure first.

- Option 1: a shape fast path in DVUI (instanced rounded rects and shadows, SDF shaders) with an SDL_GPU backend.
- Option 2: swap only the renderer layer (about 4,700 lines) for GPUI.
- Text shaping (HarfBuzz) was a separate DVUI change. DVUI uses stb_truetype; FreeType is `-Dfreetype`.

The Blitz platform replaces this decision.

## Ports

Source: `STACK-OPTIONS.md` section 10.

- The platform runs on Linux x86_64 only (target `x64glibc`; `fiber.zig` is x86_64 Linux).
- macOS: not done. The plan was to swap the context switch in `fiber.zig` for `std.Io.fiber`.
- Windows: not done. It also needs Windows TIB handling in the fibers, or minicoro.

## Motion

Source: DESIGN.md "Desktop: subscriptions, widgets 3".

- Exit animations. A removed node disappears in the same frame.
- Keyboard navigation inside `tree_view`. Tab reaches the tree, but the arrow keys do not move the selection.
- The OS reduced-motion setting. Reduced motion comes only from `BOINK_REDUCED_MOTION=1` or the test driver.
  SDL exposes no such setting; GNOME's `enable-animations` would need GSettings.
- Window move and online/offline subscriptions. SDL has no network state, and Wayland gives no window position.

## Accessibility

Source: DESIGN.md "Desktop: embedded assets, accessibility".

- A `table` is DVUI's grid (roles `grid`, `row`, `grid_cell`). The AT-SPI check does not cover it.
- The slider reports DVUI's fraction 0 to 1, not the app's value (for example 40 of 0 to 100 reads 0.4).
- Tab content is not wrapped in a `tab_panel` node.
- Lists (`each`) are plain groups, with no list role.

## Widgets, testing and release

Source: DESIGN.md (batch notes marked "Not done" or "Open").

- The window driver (`loop.zig`) has no `pick`, `slide`, `hover` or `drag`.
- Tab does not scroll a culled list. Culled rows' size estimate is the mean, so a far jump drifts.
- No manual IME check (ibus) was done.
- `cull` settles in 4 frames under the CSS layout (3 under DVUI's).
- Themes: no contrast-ratio search, no `Theme.validate`, no `theme_auto`.
- Release: no `roc bundle` URL release of the platform and no AppImage. The SDK archive
  (`scripts/package-dvui.sh sdk`) is the release artifact.

## Roc

Source: `roc-compiler-bugs.md`.

- Not filed: a headerless file with no `main!` crashes `roc check` (`post-check boxy_lowering`), even
  when it is only `y : U64` and `y = 1`. Found while reducing bug 8.
- Still open upstream: bugs 1, 3, 4, 6 and 8 (roc#13247, #13248, #13249, #13250, #13285).
- The workarounds for bugs 1, 4 and 5 are not needed on the pin (f25da45). They stay in the platform.
- Bug 9 crashes only on the pin. Moving the pin to a newer nightly fixes it (follow-up 10 of `followups.md`).

## Formatting

Source: `scripts/ci.sh` (the `fmt` step).

- `roc fmt --check` of `packages/`, `platforms/` and `examples/` is advisory. It reports "warn" and does
  not fail the run, because the tree was never formatted. About 56 files differ.

## Known issues

- Child reap race (found 2026-11-24, desktop Q10): a cancelled `Process.run!` returns at SIGTERM and the child is reaped later on the pool thread (`platforms/dvui/host/jobs.zig`, `tasks.zig`); a scope's end has the same race. `tests/dvui/apps/fsprobe.roc` hides it with a 100 ms sleep before its check. The desktop fix (wait, shielded from the cancel, for the reap) is in 3ee7da8.

## What the new platform can reuse from here

The new host may be written in Rust. "Code" means the files can be used or linked as they are.
"Design" means the approach carries over, but the code would be rewritten.

| Item | Where | Reuse |
|---|---|---|
| Scheduler: tasks, scopes, cancel, `spawn!`/`all!`/`race!`/`timeout!`, the guard and canary | `platforms/dvui/host/sched.zig`, `tasks.zig`, `guard.zig`, `hosted.zig` | Code if the host stays Zig; design for Rust. The Roc side (`Task.roc`, `Io`) is code either way. |
| Fibers: Roc on the main thread, tasks suspend mid-call | `platforms/dvui/host/fiber.zig` | Design. A Rust host can do the same with corosensei. |
| IO: completion queue, HTTP(S), stdio, files, processes, timers | `completion.zig`, `http.zig`, `stdio.zig` | Code (as a Zig static library behind a C ABI) or design. |
| TLS record layer | `zig/tls-records` | Code (a Zig library), or replaced by rustls. |
| WebSockets, the roc-websocket API | `ws.zig`, `transport.zig`, `platforms/dvui/WebSocket.roc` | The Roc API is code. The host side is code (Zig) or design (Rust). |
| Assets: images and fonts compiled into the app, `Desktop.add_assets!`, the missing-asset check line | `assets.zig`, `packages/dvui/Asset.roc` | Design. |
| AT-SPI accessibility checker | `tests/dvui/a11y/atspi.py` | Code. It checks any AccessKit app over AT-SPI. |
| Real-input test through `/dev/uinput` (opt-in, `BOINK_REAL_INPUT=1`) | `tests/dvui/window/realinput.py` | Code. |
| Manual decoration check | `tests/dvui/manual/decor.sh`, `decor_check.py` | Code, with the app paths changed. |
| Tailwind pinning: fetch, SHA-256 check, `tailwind-check` | `scripts/tailwind.sh` | Code. |
| CSS fixtures as a conformance list | `platforms/dvui/host/css/fixtures.txt` (cascade), `zig/taffy` (4,688 Taffy layout fixtures) | Design: a list of cases the new engine must pass. Blitz brings its own engine. |
| Test scripts and goldens: scripted events, seeds, golden task traces | `tests/dvui/scripts/`, `tests/dvui/sched/`, `docs/dvui/TESTING.md` | Design. The traces of `tests/dvui/sched/` are a behaviour spec for the scheduler. |
| Docs structure: README, FIRST_HOUR, CONCEPTS, COOKBOOK (checked against files by `scripts/cookbook-files.py`), TESTING, TROUBLESHOOTING | `docs/dvui/` | Design. Copy the outline and the cookbook check. |
| Release path B: SDK archive with prebuilt hosts, app tarballs | `scripts/package-dvui.sh` | Design; parts of the script are code. |
