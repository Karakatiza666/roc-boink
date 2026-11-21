# Stack options: which existing packages could replace the pieces we wrote

Status: research record, 2026-11-21 (HEAD aebf1a8). Nothing here is scheduled.

The question (the user's words): "I assume porting Taffy and some other stuff we did is not very
sustainable because it's a port we need to support. Research what stack we can use to achieve the
equivalent end result we are getting now."

The user then narrowed it:
- Rust against Zig is not the question. For each piece we wrote, which existing package, in either
  ecosystem, could replace it?
- The rendering experience matters most: CSS and Tailwind styling, layout, GPU rendering, all fitting
  the Shpadoinkle architecture and our event loop. IO, TLS and fibers are brief here.

Evidence labels: **[measured]** run or counted here; **[source]** a cited page (list at the end);
**[inferred]** reasoning, not checked.

---

## 1. Summary and recommendation

**What we own today** [measured, `wc -l`, non-generated Zig]:

| Piece | Our code | Lines |
|---|---|---|
| CSS engine | `platforms/desktop/host/css/` | 5,499 (plus 1,066 fixture lines) |
| CSS glue on the tree | `style.zig` | 1,859 |
| Layout | `zig/taffy/src` (port of Taffy 0.15.0) | 9,745 (plus 41,759 generated fixture lines) |
| Layout glue | `layout.zig`, `place.zig` | 2,125 |
| Renderer layer (DVUI) | `walk`, `widgets`, `widgets3`, `cull`, `windows`, `loop`, `props`, `decor` | 7,865 |
| IO | `ws.zig`, `transport.zig`, `http.zig`, `completion.zig`, `zig/tls-records` | 3,697 (`tls-records`: 314 lines of code) |
| Fibers and scheduling | `fiber.zig`, `sched.zig`, `tasks.zig`, `guard.zig` | 5,209 |
| Engine (shared with the web) | `hostlib/engine/` | 2,364 |

Text shaping, painting, widgets, IME, windowing, the headless backend, accessibility and Tailwind
are not ours. They come from DVUI, SDL3, AccessKit and the Tailwind CLI.

**Ranked recommendation:**

1. **Primary: keep the architecture and keep both the CSS engine and the Taffy port.** Freeze the
   port at Taffy 0.15 semantics. Sync with upstream only when we need something, at most once a
   quarter, using the upstream fixtures as the gate.
   - Why: the port is finished and passes every fixture it runs (4,688). It covers what Tailwind
     emits for layout. DVUI is a library we call each frame, so our loop, scheduler and fibers stay
     as they are.
   - Nothing on the market replaces our CSS engine without also replacing DVUI. The one real
     replacement, Stylo, comes as part of Blitz (option 3).
2. **Fallback: replace only `zig/taffy` with upstream Rust Taffy behind a thin C ABI shim.**
   - The shim is about 600–1,000 lines of Rust [inferred]. `layout.zig` keeps the same role.
   - Ship the shim as a prebuilt static library, as we already do for AccessKit. Our host already
     links one Rust static library (DVUI's AccessKit, through `accesskit-c`) [measured, `build.zig`].
   - Switch when the port costs more than the shim, for example when we need two upstream feature
     releases in a row.
3. **Watch, do not adopt yet: Blitz components (`blitz-dom` + `blitz-paint` + Vello), driven by our
   own loop.** This is the only "different stack" that deletes most of our rendering code. It
   replaces our CSS engine, the Taffy port, DVUI's text and painting, and most of the renderer layer.
   - Blocking today: beta status, IME and `<select>` still in progress, no menus, dialogs, tables,
     tree view or colour picker as widgets, and Stylo releases a breaking version every month.
   - Revisit when Blitz 0.3 is stable with IME done. A spike can check the glue size given in 8.3.

**Upstream Taffy moves fast. This is the strongest argument against the port** [measured]:

- Nine releases since 0.9.2 (2025-11-22), six of them breaking minor versions in 2026.
- About 274 commits in 2026; 51 commits on `main` since 0.15.0 (2026-10-12).
- Changed lines per release, in `src/` (in `src/compute/`): 0.12→0.13: 2,854 (2,348);
  0.13→0.14: 4,986 (3,628); 0.14→0.15: 6,237 (4,401); 0.15.0→0.15.1: 517 (491).

**Its cost is bounded** [inferred]:

- Upstream is not changing the core algorithms. It adds features (RTL, floats, sizing keywords,
  `position: fixed`, safe alignment) and fixes edge cases, each with new Chrome fixtures.
- We do not need most of it. We skip RTL, and upstream's API changes do not apply to a port.
- Each sync is mechanical: regenerate the fixtures, diff `src/compute/`, port the diff, run the
  fixtures. Estimate: one to four agent-days per breaking release, less for a patch release.
- A shim has a cost too. Every breaking release changes the style types (alignment structs,
  `Option` removal, `CompactLength` tags), and the shim and the mapping in `layout.zig` must follow.
  That is perhaps a quarter of the port's sync cost, plus a Rust toolchain or prebuilt artifacts.

**Surprises:**
- We already link Rust. AccessKit is a Rust static library inside the Zig host.
- Rust platform hosts are fully supported by the Zig-based Roc compiler (`RustGlue.roc`; basic-cli
  0.28.1 and roc-gui are Rust hosts). See 9.
- No maintained C binding for Taffy exists. Yoga has no released grid support (last release 3.2.1,
  2024-12). libcss has no grid and no custom properties.
- curl's C library does HTTP, TLS and WebSockets together. It is the only one-package replacement
  for our IO pieces (its WebSocket API status is unverified here).

---

## 2. Comparison table (rendering stacks)

"Loop" says who owns the event loop: **lib** = a library we call each frame (DVUI today), our host
keeps the loop; **fw** = a framework that owns the loop and calls us back.

| Stack | Loop | CSS / Tailwind | Layout | GPU | Widgets, IME, a11y | Headless tests | What we would delete | What we would own instead | Maturity, licence |
|---|---|---|---|---|---|---|---|---|---|
| **Today: DVUI + our CSS + Taffy port** | lib | ours: Tailwind v4 output parses; paint subset (section 8 of styling-css.md) | flex, grid, block, absolute | SDL_Renderer (GL/Vulkan), CPU tessellation | DVUI: full set, IME, AccessKit | DVUI testing backend, 62 rect goldens | – | ~15k lines CSS + layout, ~10k glue | DVUI active, MIT |
| **A. Same, upstream Taffy via C shim** | lib | same | same, always current | same | same | same | `zig/taffy` (9.7k) | ~0.6–1k Rust shim, style mapping | Taffy MIT, very active |
| **B. Blitz parts, our loop** (`blitz-dom`, `blitz-paint`, `anyrender_vello`) | lib | Stylo: near browser; Tailwind fully | Taffy: flex, grid, block, table (via grid), floats | Vello on wgpu (compute) | HTML form controls; IME in progress; AccessKit tree built by `blitz-dom` | `blitz-dom` without a window; CPU pixels via `anyrender_vello_cpu` | CSS engine, Taffy port, `style`, `layout`, `place`, `walk`, `widgets*`, `props` (~27k) | Rust shim ~2–4k, Zig DOM glue ~2k, HTML widgets for menus, dialogs, tables | Beta 0.3.0-beta.4, MIT/Apache; Stylo MPL-2.0 |
| **C. Blitz with `blitz-shell`** | fw (winit) | as B | as B | as B | as B, plus menus via muda | needs B's path anyway | as B, plus `loop`, `windows`, `decor` | as B, plus loop inversion ~0.5–1k | as B |
| **D. GPUI + gpui-component** | fw | none: styles are Rust method calls; keep our CSS engine | Taffy inside | own SDF renderer (Metal, Vulkan via blade, DX) | rich component set; IME; a11y partial [inferred] | `TestAppContext` | Taffy port, DVUI renderer layer | Rust renderer layer ~5–8k, loop inversion | gpui on crates.io stale (0.2.2, 2025-10); git pin; Apache-2.0 |
| **E. Slint** | fw; custom `Platform` lets us own it | none (`.slint` language) | own + Taffy flexbox | Skia, FemtoVG | good widgets, IME, AccessKit | `slint::testing` | – | a dynamic tree mapping through `slint-interpreter` | 1.19 (2026-11-16); GPL-3 / royalty-free / commercial |
| **F. RmlUi** | lib | RCSS dialect; v4 output fails (no `@layer`, `@property`, `oklch`) | flex, no grid | GL3, Vulkan, SDL backends | own controls; IME on SDL (6.3); no a11y | none built in | parts of the CSS engine | C shim over a C++ API ~1–2k | 6.3 (2026-08), MIT |
| **G. System webview (wry) / CEF** | fw (GTK on Linux); CEF has an external pump | full browser | full browser | browser compositor | browser: IME, a11y | WebDriver | the whole renderer, CSS and layout | IPC bridge; web platform in a webview | wry active, Apache/MIT; CEF BSD |
| GTK4, Qt QSS | fw | own CSS subset for looks only | own layout | GSK / CPU raster (QSS) | native | Xvfb | – | – | not a CSS layout engine: out |
| litehtml, Ultralight, Sciter, Servo | lib (Servo: fw-ish) | partial / WebKit / dialect / full | weak flex / full / own / full | we draw / own GPU driver / Skia / WebRender | none / – / own / browser | – | – | – | covered in styling-css.md Appendix A: out |

---

## 3. CSS parsing, selectors and cascade

**Ours:** `css/` (5,499 lines) plus `style.zig` (1,859). Tokenizer, selectors with HTML element
aliases, cascade with origins, `@layer` and `!important`, `var()`, `calc()`, `oklch`, `color-mix`,
`lab`/`lch`, media queries, nesting, `@supports`, `@property`, incremental restyle and style sharing.
It is scoped to what Tailwind v4 emits and is fixture-tested.

| Candidate | Lang | Maturity, activity | Coverage of our piece | Toolchain |
|---|---|---|---|---|
| **Stylo** (Servo, Firefox's style engine) | Rust | Production grade. Very active; 12 breaking releases in 2026 (0.12 → 0.24) [measured, crates.io] | Everything we do and much more: the full cascade, all values, invalidation, parallel styling | Rust crate. It must style a tree that implements its `TElement`/`TNode` traits, so in practice our tree moves into Rust (that is what `blitz-dom` is). MPL-2.0 (file-level copyleft; fine to link) |
| **lightningcss** | Rust | 1.0.0-alpha.72 (2026-07). Tailwind v4 itself uses it | Parser, transformer, minifier, lowering (nesting, colours). **No selector matching on a tree, no cascade** | Rust crate, MPL-2.0. Usable at build time as a CLI to lower Tailwind output to simpler CSS |
| **cssparser + selectors** (Servo building blocks) | Rust | Very active (0.38, 0.43) | Tokenizer and selector matching only. We would still own the cascade, values, `var`/`calc`, media | Rust crate; matching calls back into our tree through traits |
| **libcss** (NetSurf) | C | Active, small | CSS 2.1 plus flex and multi-column properties. No grid, no custom properties, no modern colours [measured, `properties.gen`] | C, MIT |
| katana-parser | C | Abandoned (2016) | Parser only | – |
| Zig packages | Zig | No maintained CSS cascade library found | – | – |

**Verdict: keep ours.** Only Stylo covers the piece, and it is not a drop-in library. It wants to
own the DOM. Adopting it means adopting `blitz-dom` (option B), which also replaces DVUI. A partial
swap (cssparser + selectors) would save about 2k lines and add a second language at the hottest
boundary. One cheap idea: run lightningcss at build time with a browser target to lower colours and
nesting. We already parse all of it, so the gain is small.

---

## 4. Layout (the Taffy port)

**Ours:** `zig/taffy` (9,745 lines; block, flexbox, grid, absolute, floats, cache, rounding; all
4,688 fixtures it runs pass) plus `layout.zig`/`place.zig` (2,125) mapping computed style to Taffy
styles, measuring DVUI widgets and text, and placing widgets through `Options.rect`.

| Candidate | Lang | Maturity, activity | Coverage | Toolchain |
|---|---|---|---|---|
| **Taffy (upstream)** | Rust | 0.15.1 (2026-10-25); releases every 2–8 weeks; used by Bevy, Zed (GPUI), Slint, Blitz, Servo [source] | Superset of our port: plus RTL, sizing keywords, `fixed`, current fixes. No C binding exists [measured: no `bindings/` or FFI crate in the repo or on crates.io] | Rust crate. Needs our own `extern "C"` shim and a Rust toolchain, or prebuilt per-target artifacts like `accesskit-c` |
| **Yoga** (Meta) | C++ with a C API | 3.2.1 is the last release (2024-12). Grid is a nine-part PR series opened in 2026, unreleased [source] | Flexbox only. No grid, no block flow | C API: links from Zig easily |
| **Clay** | C, single header | Active until 2026-05; 18k stars; Zig bindings maintained [source] | Not CSS. Flex-like boxes only: no grid, no CSS semantics | C, zlib. Easy from Zig |
| Zig layout packages | Zig | Nothing CSS-complete besides our port | – | – |

**The port's ongoing cost** (numbers in section 1): upstream ships a breaking release about every
six weeks, with 500–6,200 changed lines each. Our port does not have to follow. A sync costs one to
four agent-days per breaking release [inferred]. The fixtures make every sync verifiable.

**The shim's cost** [inferred]:
- About 600–1,000 lines of Rust. It holds a `TaffyTree` that mirrors our layout tree, with set-style,
  mark-dirty, compute (with a measure callback into Zig) and read-layout functions.
- `layout.zig` still converts our computed style to C structs; that part does not shrink.
- Each breaking release touches the shim's style mapping.
- A Rust static library adds roughly 0.3–1 MB stripped. Windows needs the MSVC-or-GNU target to
  match Zig's.

**Verdict: keep the port, frozen; sync on need.** Switch to the shim (fallback 2) if syncs start to
cost more than a few days a quarter. Neither Yoga nor Clay covers grid, so they are not options.

---

## 5. Text shaping and fonts

**Ours: nothing.** DVUI draws text from a stb_truetype glyph atlas. There is no shaping: no
ligatures, complex scripts or bidi (styling-css.md, section 8). FreeType is a DVUI build flag. This
is a gap, not a maintenance burden.

| Candidate | Lang | Maturity | Coverage | Toolchain |
|---|---|---|---|---|
| HarfBuzz + FreeType | C/C++ | The reference; Zig build packages maintained by allyourcodebase (2026-10) [source] | Shaping and rasterizing. Line breaking and bidi are separate (ICU or SheenBidi) | C; builds with `zig build` |
| kb_text_shape | C, single header | Young | Shaping for most scripts | C |
| **Parley** (+ harfrust, swash, fontique) | Rust | 0.13 (2026-11-12); monthly breaking releases; used by Blitz, Xilem, Vello [source] | Full rich-text layout: shaping, bidi, line breaking, font fallback | Rust crate |
| harfrust (HarfBuzz port to Rust) | Rust | 0.16.1 (2026-11-19), HarfBuzz org | Shaping only | Rust crate |
| cosmic-text | Rust | 0.19 (2026-04) | Shaping and layout (System76) | Rust crate |

**Verdict:** if shaping becomes a requirement, it is a DVUI change (HarfBuzz through a font backend),
offered upstream. Blitz brings Parley for free.

---

## 6. Painting and GPU

**Ours: nothing.** DVUI tessellates on the CPU, and SDL_Renderer rasterizes on GL or Vulkan.
RENDERER-OPTIONS.md already plans the upgrade path: an instanced SDF shape path on DVUI's `sdl3gpu`
backend first, GPUI only as an escape hatch.

| Candidate | Lang | Loop | Maturity | Notes |
|---|---|---|---|---|
| DVUI `sdl3gpu` backend | Zig | lib | In DVUI today | The planned first step |
| **Vello** (wgpu compute) / vello_hybrid / vello_cpu | Rust | lib | 0.12 (2026-11-11), roughly bimonthly breaking releases [measured] | What Blitz paints with. vello_cpu gives deterministic CPU pixels for tests |
| Skia | C++ | lib | Production; huge build | Used by Slint and Blitz (optional backend) |
| ThorVG | C++ with a C API | lib | Active | Vector graphics; GL and WebGPU backends |
| femtovg | Rust | lib | 0.28 (2026-10) | NanoVG-style on GL; Slint uses it |

**Verdict: keep DVUI's renderer**, as RENDERER-OPTIONS.md says. A painter alone does not help us:
painting needs the widgets and style to come with it.

---

## 7. Widgets, IME and accessibility

**Ours:** the mapping from our tree to DVUI widgets (`widgets.zig`, `widgets3.zig`, `walk.zig`,
`props.zig`). The widgets themselves are DVUI's: text entry with IME, menus, dialogs, tables, tree
view, colour picker. Accessibility comes from DVUI's AccessKit integration, read back over AT-SPI in
our tests.

| Candidate | Lang | Loop | Coverage of today's widget set | IME | a11y |
|---|---|---|---|---|---|
| **DVUI** (today) | Zig | lib | All of it | yes | AccessKit |
| Blitz HTML controls | Rust | lib (`blitz-dom`) or fw (`blitz-shell`) | `input`, `textarea`, checkbox, radio, button. `<select>` was just opened as a PR (2026-10-28). No menus, dialogs, tables, tree view or colour picker as widgets: we build them in HTML and CSS, as on the web | In progress: five open IME issues in 2026-09 to 2026-11 (composition events, underline, cursor area) [source] | AccessKit tree from `blitz-dom` |
| gpui-component | Rust | fw (GPUI) | Very rich: inputs, tables, trees, menus, dialogs, date pickers. Weekly releases (0.10.0, 2026-11-16) | yes | partial [inferred] |
| Slint std-widgets | Rust (C++ API too) | fw, or custom platform | Good | yes | AccessKit |
| egui / iced | Rust | lib (egui) / fw (iced) | Good | yes | AccessKit (egui) |
| RmlUi controls | C++ | lib | Basic form controls | SDL backends (6.3) | none |

**Verdict: keep DVUI.** Every alternative with a comparable widget set is a framework, or it brings
none of our CSS. Blitz's model (widgets are HTML elements styled by CSS) fits Shpadoinkle best: the
web's `packages/html` already works that way. It is not complete yet.

---

## 8. Event loops: libraries against frameworks

Our host owns the loop (`loop.zig`): it drains the completion queue, runs `sched.turn` between
frames, sleeps until `tasks.waitBound()`, wakes on a completion through the waker, dispatches widget
results after the frame, and never calls Roc during a frame. DVUI, RmlUi, Clay, litehtml,
`blitz-dom` and Vello are libraries: the loop stays ours and nothing below changes.

### 8.1 What inverting control takes, per framework

| | Wake from our completion queue | Our wait bound | Modal / nested loops | Their executor vs ours | Headless driving |
|---|---|---|---|---|---|
| **winit** (`blitz-shell`, wry's tao) | `EventLoopProxy` (0.30: `send_event`; 0.31 beta: `wake_up()` → `ApplicationHandler::proxy_wake_up`) [docs] | `ControlFlow::WaitUntil(deadline)` | Windows move/size loops and macOS menu tracking keep calling the handler; `pump_app_events` lets us keep our loop on Linux and Windows, with caveats on macOS | none of its own; blitz-net brings tokio (optional, we would not use it) | none: winit needs a display. Use `blitz-dom` directly instead |
| **GPUI** | a foreground task (`cx.spawn`) awaiting an async channel that the completion thread feeds | `cx.background_executor().timer(d)` awaited in that task | macOS menus and resizing run inside its loop; it has no blocking modal API | it has its own foreground and background executors; our scheduler runs as one foreground task | `TestAppContext` / `VisualTestContext` (`test-support`); roc-gui builds its whole test harness on it |
| **Slint** | `slint::invoke_from_event_loop` (thread-safe) | `slint::Timer::single_shot` | dialogs are non-blocking windows | `slint::spawn_local`; compatible | `slint::testing` backend. Or skip its loop: a custom `slint::platform::Platform` with `update_timers_and_animations()` and `duration_until_next_timer_update()` lets our loop drive it |
| **GTK4 / glib** (and wry on Linux) | `g_unix_fd_add` on our eventfd, or `MainContext::invoke` | `g_timeout_add` | no blocking dialogs in GTK4 (all async) | glib's `spawn_local`; compatible | needs a display (Xvfb, Broadway) |
| **CEF** | `CefPostTask(TID_UI)` | `external_message_pump` + `OnScheduleMessagePumpWork(delay)` | browser-managed | separate processes | WebDriver |

### 8.2 Running `sched.turn` and Roc fibers inside their callbacks

This is safe under four rules [inferred from `fiber.zig`, `sched.zig` and DESIGN.md R1–R18]:

1. **Fibers always return to the turn that resumed them.** A fiber is resumed from `sched.turn` and
   switches back to it before `sched.turn` returns. The foreign frames below `sched.turn` on the main
   stack are never switched away from. So calling `sched.turn` from a winit, GPUI, Slint or glib
   callback is like calling any function.
2. **No unwinding across a switch.** Build Rust with `panic = "abort"` (roc-gui does). Zig and Roc
   do not unwind.
3. **No reentrancy.** If a hosted call on a fiber can make the framework dispatch events (a blocking
   clipboard read, a native file dialog that pumps the loop), our callback could run `sched.turn`
   again while one is in progress. `guard.zig` already detects this; renderer calls must stay
   enqueued and applied after the turn, as today.
4. **Do not call framework APIs from a fiber stack.** Some platform code checks stack bounds, and
   Rust stack probes need guard pages (ours are 256 KiB). Today's contract already obeys this: Roc
   writes the tree, and the renderer reads it after the turn.

Rule 4 holds today. With a framework, rule 3 needs care around native dialogs.

### 8.3 Can the frameworks be used without their loop? Glue sizes [inferred]

| Option | Without the loop? | Glue we would write | Lines deleted |
|---|---|---|---|
| **Blitz, our loop** | Yes: `blitz-dom` is "designed to be driven by external code"; `blitz-paint` paints into any `anyrender` scene; `blitz-shell` is optional [source] | Rust: a C ABI over the DOM mutator (create, insert, remove, set attribute, set text: ~40 calls), forward SDL input and IME events, a wgpu surface from the SDL window handle, an AccessKit adapter, about 2–4k lines. Zig: the engine's template operations to DOM calls, about 1.5–2k lines (the wasm host already emits the same operations for the browser) | CSS engine, Taffy port, `style`, `layout`, `place`, `walk`, `widgets*`, `props`: about 27k (51k more in generated fixtures) |
| Blitz with `blitz-shell` | – | as above, plus loop inversion about 0.5–1k | plus `loop`, `windows`, `decor` (2.6k) |
| GPUI | No (no pump mode) | Rust renderer layer about 5–8k: elements from our tree and computed style, widgets from gpui-component, loop inversion. Our CSS engine stays: GPUI has no CSS | Taffy port, DVUI renderer layer |
| Slint | Yes (custom `Platform`) | A mapping from a dynamic tree onto Slint's compiled or interpreted components. Awkward for arbitrary trees. Our CSS engine stays | little |
| Webview | No | IPC bridge between native Roc and DOM patches, or run the existing web platform in the webview and move IO to the host over IPC | the whole renderer and CSS; but also the native host's role |

**The Blitz path has a bonus:** its widgets are HTML elements, so the web frontend `packages/html`
could drive the desktop too. Desktop and web would share one view vocabulary. Culling has to move
from `cull.zig` to spacer elements in the engine, because Blitz has no list virtualization.

---

## 9. IO, TLS, WebSockets (brief)

- **HTTP** is already `std.http.Client` on a `std.Io.Threaded` pool. Only the glue (`http.zig`, 482
  lines) is ours. Keep it.
- **TLS (`tls-records`, 314 lines of code):** it exists because std's record layer has KeyUpdate,
  flush and data-race bugs (tls-options.md). We found no upstream fix of these in Zig 0.17. A related
  April 2026 std commit only validates the KeyUpdate length [source].
  - Alternatives: ianic/tls.zig (5.6k lines, one maintainer, the documented fallback), rustls (Rust),
    OpenSSL (C).
  - Keep `tls-records`. It is smaller than any dependency and is tested on the wire.
- **WebSockets** (`ws.zig` 1,227 and `transport.zig` 528, nonblocking `poll` IO threads).
  Alternatives:
  - karlseguin/websocket.zig: MIT, active, has a client, but blocking per thread.
  - tungstenite: Rust.
  - curl's C library: HTTP, TLS and WebSockets in one package. Check that its WebSocket API is
    still marked stable before relying on it (I recall it left experimental status in 8.11; not
    verified here) [inferred].
  - Keep ours. Revisit curl if the IO code grows: it would replace `http.zig` glue, `ws.zig`,
    `transport.zig` and `tls-records` together, at the cost of a C dependency.
- **Async runtime** (`completion.zig`, `jobs.zig`):
  - Zig: std 0.17's `std.Io` has `Threaded`, `Uring`, `Kqueue` and `Dispatch` back ends; also
    libxev and zio (active).
  - Rust: tokio, smol.
  - Keep ours. Move to an evented `std.Io` back end when it stabilizes.

## 10. Fibers and scheduling (brief)

- **Ours:** `fiber.zig` (309 lines, x86_64 Linux only), plus the scheduler, tasks and guard (4.9k).
  Roc stays on the main thread, and tasks suspend in place in mid-call.
- **Zig:** std 0.17's `std.Io.fiber` already gives the context type we use and a context switch for
  x86_64, aarch64 and riscv64. That covers most of the macOS port. zio offers stackful coroutines.
- **C:** minicoro (single header) handles Windows fibers and arm64.
- **Rust:** corosensei (Wasmtime's; x86, Arm, RISC-V; Windows; 0.3.4, 2026-05) and may.
- **Verdict:** keep the scheduler, because it is the design. For macOS and Windows, swap the switch
  core in `fiber.zig` for `std.Io.fiber` plus Windows TIB handling, or for minicoro. A Rust host
  could keep the same design with corosensei. The concurrency model would not change.

## 11. Windowing and decorations; headless tests; Tailwind (brief)

- **Windowing:** SDL3 is not ours. `decor.zig` (605 lines) draws client-side decorations on Wayland
  without xdg-decoration (GNOME).
  - Alternatives: libdecor (C; already an opt-in through SDL; its GTK plugin aborted here),
    winit + sctk-adwaita (Rust), GTK.
  - Keep: it is small and works.
- **Headless tests:** `script.zig`, `runner.zig` and `checks.zig` (2,634 lines) drive DVUI's testing
  backend; 62 rect goldens and 33 style goldens.
  - The replacements follow the renderer: `blitz-dom` with no window (layout rects straight from the
    DOM, pixels from `anyrender_vello_cpu`), GPUI `TestAppContext`, `slint::testing`, WebDriver.
  - Any renderer swap means new goldens. The scripts' vocabulary (click, type, read rects) carries
    over [inferred].
- **Tailwind:** the pinned standalone CLI (v4, MIT) generates CSS from our `.roc` sources. It is not
  our code.
  - Rust Tailwind-like crates (encre-css, railwind) are partial and v3-era.
  - Keep the CLI.

---

## 12. What the replacements add up to

Take the best existing package for each piece, ignoring language:

| Piece | Best replacement | Language |
|---|---|---|
| CSS cascade | Stylo | Rust |
| Layout | Taffy | Rust |
| Text | Parley (or HarfBuzz) | Rust (or C) |
| Painting | Vello (or keep DVUI) | Rust (Zig) |
| Widgets, a11y | Blitz controls + AccessKit (or keep DVUI) | Rust (Zig) |
| Windowing | winit (or keep SDL3) | Rust (C) |
| TLS, WS, HTTP | keep ours / curl / rustls + tungstenite | Zig / C / Rust |
| Fibers | keep ours / corosensei | Zig / Rust |

- **The rendering pieces pull strongly toward Rust.** The strongest candidates are all Rust and
  already compose: Stylo + Taffy + Parley + Vello + AccessKit is exactly Blitz. No Zig or C package
  replaces our CSS engine, and no C package replaces the Taffy port with grid. So "replace our
  rendering code with upstream" in practice means "adopt Blitz's components".
- **The IO and fiber pieces do not pull either way.** They are small, finished and tested, and Zig's
  std covers more each release.
- **Roc hosts in Rust are well supported today** [measured, `zig-out/roc-src`]:
  - The Zig-based compiler ships `src/glue/src/RustGlue.roc` (3,178 lines) next to `ZigGlue.roc`.
  - Its CI builds Rust hosts (`test/glue/*/host.rs`) and checks a Rust ABI lock.
  - basic-cli 0.28.1 (2026-11-13) is a Rust host on the new compiler, using a generated
    `roc_platform_abi.rs`. roc-gui is a Rust host on GPUI.
  - Our hosted functions (`hosted.zig`: `roc_call`, `roc_spawn`, `roc_take`, erased callables) map
    onto RustGlue's typed helpers one for one [inferred].
- **The web platform** shares `hostlib/engine/` (2,364 lines of Zig compiled to wasm32). A Rust
  desktop host could link it as a Zig static library, or port it (small).
- **Two languages are already the status quo.** The host links AccessKit's Rust static library. So
  option A (one Taffy shim) adds no new kind of build step. Option B moves the bulk of the
  rendering into one Rust library and leaves the Zig host as the loop, scheduler, IO and Roc glue.
  An all-Rust host only becomes the simpler choice if B is adopted, because then most of the code
  that remains in Zig is IO, scheduling and glue around a Rust core.

**Bottom line:** today, the cheapest stack to maintain is the one we have. The CSS engine has no
drop-in replacement. The Taffy port is finished and can stay frozen, and the shim is the fallback.
The only stack that would let us delete most of our rendering code is Blitz's. Adopting it is a bet
on a beta whose missing pieces (IME, `select`, rich widgets) are exactly what DVUI gives us today.

---

## Sources

- Taffy: https://github.com/DioxusLabs/taffy, CHANGELOG https://raw.githubusercontent.com/DioxusLabs/taffy/main/CHANGELOG.md,
  versions https://crates.io/crates/taffy (release diffs measured from the published `.crate` archives
  0.9.2–0.15.1 under `.tmp/stack/`)
- Blitz: https://github.com/DioxusLabs/blitz (README: status beta, crate roles, licences),
  https://blitz.is/status/css, issues on IME and `<select>` in the same repo; versions
  https://crates.io/crates/blitz-dom
- Stylo: https://github.com/servo/stylo, https://crates.io/crates/stylo
- lightningcss: https://github.com/parcel-bundler/lightningcss; cssparser and selectors:
  https://crates.io/crates/cssparser, https://crates.io/crates/selectors
- libcss: https://github.com/netsurf-browser/libcss (`src/parse/properties/properties.gen`)
- Yoga: https://github.com/react/yoga/releases (3.2.1, 2024-12-13); grid PR series
  https://github.com/react/yoga/pulls
- Clay: https://github.com/nicbarker/clay; Zig bindings https://github.com/johan0A/clay-zig-bindings
- Parley https://github.com/linebender/parley; Vello https://github.com/linebender/vello;
  harfrust https://github.com/harfbuzz/harfrust; HarfBuzz/FreeType Zig packages
  https://github.com/allyourcodebase/harfbuzz, https://github.com/allyourcodebase/freetype
- GPUI: https://github.com/zed-industries/zed (crates/gpui), https://crates.io/crates/gpui (0.2.2);
  gpui-component https://github.com/longbridge/gpui-component; roc-gui
  https://github.com/lukewilliamboswell/roc-gui (Cargo.toml pins a Zed fork)
- Slint: https://slint.dev/blog/slint-1.16-released (FlexboxLayout on Taffy),
  https://crates.io/crates/slint, licence https://github.com/slint-ui/slint/blob/master/LICENSE.md,
  platform API https://docs.rs/slint/latest/slint/platform/
- RmlUi: https://github.com/mikke89/RmlUi/blob/master/changelog.md (6.3: custom properties, SDL IME)
- winit: https://docs.rs/winit (EventLoopProxy, ControlFlow, pump_events); wry
  https://github.com/tauri-apps/wry; CEF external pump
  https://bitbucket.org/chromiumembedded/cef/wiki/GeneralUsage
- glib main loop: https://docs.gtk.org/glib/main-loop.html
- AccessKit: https://github.com/AccessKit/accesskit, https://github.com/AccessKit/accesskit-c
- Roc: basic-cli https://github.com/roc-lang/basic-cli (0.28.1, `src/roc_platform_abi.rs`); glue in
  the compiler source `zig-out/roc-src/src/glue/` (README, `RustGlue.roc`) and `test/glue/*/host.rs`
- Zig std TLS KeyUpdate length check (April 2026): commit 6c7637d in the Zig repository (seen on a mirror)
- curl WebSocket: https://curl.se/docs/websocket.html
- WebSocket and IO packages: https://github.com/karlseguin/websocket.zig, https://github.com/mitchellh/libxev,
  https://github.com/lalinsky/zio, https://github.com/ianic/tls.zig, https://crates.io/crates/tungstenite
- Fibers: https://github.com/Amanieu/corosensei, https://github.com/edubart/minicoro
- Earlier evaluations in this repo: docs/gpu/styling-css.md (Appendix A), docs/gpu/RENDERER-OPTIONS.md,
  docs/gpu/tls-options.md, docs/gpu/comparison-terracotta-roc-gui.md
