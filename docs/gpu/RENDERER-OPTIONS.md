# Renderer options if DVUI's rendering is not fast enough

Status: decision record, 2026-11-20. Nothing here is scheduled. Act on it only when measurements show
that rendering or CPU overhead per frame is a real problem for an app (dense views, long text, 120 Hz
scrolling, many shadows, battery use). Until then the DVUI path stays.

## Where the cost is today

The desktop host draws through DVUI's SDL3 backend:

- Widgets call `Rect.fill` / `Rect.stroke` (DVUI `src/Rect.zig`), which build a `Path` and tessellate it
  into triangles on the CPU (`src/Path.zig` `fillConvex`, `stroke`). Shadows are triangles with alpha
  fades.
- The backend interface only sees `drawClippedTriangles(texture, vertices, indices, clip)` plus texture
  calls (`src/Backend.zig`). SDL's 2D renderer (`SDL_RenderGeometryRaw`) sends them to the GPU (OpenGL or
  Vulkan).
- Text is a stb_truetype glyph atlas drawn as quads. No shaping (no ligatures or complex scripts).
  FreeType is one build flag away (`-Dfreetype`).
- Every frame that runs (only on input, a dirty tree, a timer, or a completion; idle CPU is 0), the host
  walks the visible tree into DVUI and DVUI repaints the whole window. Culling keeps the walk small
  (about 70 µs for a 100,000-row list, batch 2A).

GPUI (Zed) differs in the renderer: rounded rects, borders and shadows are signed-distance-field shaders
fed by small per-instance records, drawn in a few instanced draws per frame, with platform text shaping.
The GPU still rasterizes in our case; the gap is CPU-side tessellation and text shaping.

## The renderer boundary in our host

The host is already split. Everything except the renderer layer is renderer-agnostic (line counts at
commit 2c1e9c0):

| Layer | Files (`platforms/desktop/host/`) | Lines | Renderer-specific |
|---|---|---|---|
| Engine: templates, holes, keyed lists, gates | `engine/*.zig` | | no |
| Retained tree: nodes, kinds, dirty flags, cells, edit buffers | `tree.zig` | | no |
| Scheduler, fibers, tasks, guard | `sched.zig`, `fiber.zig`, `guard.zig`, `tasks.zig`, `hosted.zig`, `roc.zig` | | no |
| I/O: completion queue, HTTP, WebSockets, TLS, stdio | `completion.zig`, `http.zig`, `ws.zig`, `transport.zig`, `stdio.zig`, `zig/tls-records` | | no |
| Test runner and checks | `runner.zig`, `checks.zig`, `script.zig` | | partly (the DVUI testing-backend driver) |
| **Renderer layer** | `walk.zig`, `widgets.zig`, `cull.zig`, `windows.zig`, `loop.zig`, `props.zig` (to `dvui.Options`) | ~4,700 | **yes** |
| Everything renderer-agnostic above | | ~12,700 | |

The contract the renderer layer implements (all in Zig today):

- **Input:** the retained `Tree` (`tree.zig` `Node`, `Kind`, parsed `Style`, text/value cells, `edit`
  buffers, flags `hovered`/`focused`/`disabled`/`composing`, dirty flags `layout`/`paint`/`state` with
  `subtree` propagation). The renderer reads it each frame and clears dirty flags.
- **Output:** widget results become records `(node, block, handler, event, data)` dispatched **after**
  the frame walk through `E.dispatch(block, index, data)` (engine.zig). The renderer never calls Roc
  during a frame.
- **Text entry sync:** a model value is written into the widget's buffer only when its cell changed and
  differs from the buffer, as a splice that keeps the caret; the splice must not come back as `input`
  (walk.zig `syncValue`, round2-ui.md 6).
- **Loop and scheduler:** the loop drains the completion queue and runs `sched.turn` between frames,
  wakes on completions through the queue's waker (`tasks.setWaker`, today `dvui.refresh`), bounds its
  wait by `tasks.waitBound()`, calls `tasks.afterHandlers()` after dispatch, and `tasks.shutdown()` on
  exit (R17). Roc and all fibers stay on the main thread.
- **Windows:** the first `window` node is the main window, other mounted `window` nodes are OS windows
  (windows.zig).
- **Culling:** `each` inside `scroll` walks only visible rows using cached sizes (cull.zig).
- **Tests:** the headless driver (script.zig `Dv`) clicks and types into real widgets on DVUI's testing
  backend; rect and style goldens come from it.

## Options, in the order to try them

### 1. A shape fast path in DVUI, with an SDL_GPU backend (try first)

- Add an optional backend hook to DVUI, for example `drawRoundedRects(instances)` and
  `drawShadows(instances)`. `Rect.fill` / `Rect.stroke` and box shadows call it when the backend provides
  it, and tessellate as today otherwise. Tens of lines; no behaviour change for other backends.
- A backend on SDL3's GPU API (Vulkan, Metal, D3D12; DVUI already ships an `sdl3gpu` backend to start
  from) draws the instances with SDF shaders in a few instanced draws, and batches the remaining
  triangles (paths, icons) and text quads.
- Text shaping (HarfBuzz) would be a separate DVUI change.
- **Keeps:** one language, all DVUI widgets (text entry, IME, menus, dialogs, a11y), the headless testing
  backend and every golden, the web target.
- **Rule:** the DVUI change goes upstream as a PR; carry it as a small documented patch only until it
  merges (no long-lived fork).

### 2. Swap only the renderer layer for GPUI (the escape hatch)

If option 1 is not enough, replace the ~4,700-line renderer layer, and keep the ~12,700 renderer-agnostic
lines and the whole Roc side:

- A Rust static library (GPUI) exposes a C ABI: tree snapshots or patches and frame calls in, widget
  event records out. The Zig host links it, as it links DVUI today.
- **Fit:** GPUI rebuilds element trees per render, so walking our tree into `div().flex()...` elements
  is natural; Taffy (CSS flex) matches our layout props better than DVUI's model; each Shpadoinkle block
  can map to a GPUI view that re-renders only when its holes change, which suits fine-grained updates;
  GPUI brings its SDF renderer and text shaping.
- **Costs:**
  - GPUI owns the main loop and has a main-thread executor. Invert the loop: GPUI drives, and the Zig
    scheduler is pumped from GPUI (completion waker → GPUI's notify; `waitBound` → a GPUI timer). Roc
    fibers only need the main thread, which GPUI's foreground executor provides.
  - GPUI's core has primitives, not widgets: text input with IME, menus, dialogs, tabs, tables come from
    Zed's `ui` crate or `gpui-component`, or are built. Expect to rebuild part of what `widgets.zig` gets
    from DVUI.
  - Two languages in one host; GPUI has historically been a fast-moving git dependency, so pin it and
    budget for churn.
  - The DVUI testing backend goes away: the golden tests need a GPUI test-context driver and new goldens.
  - No web target from this renderer (the web keeps the block platform).
- **Not** a full Rust rewrite of the host (roc-gui's approach): that would discard the tested engine,
  scheduler and networking for no rendering gain.

### Not recommended

- A custom DVUI backend alone (no DVUI change): it only sees triangles, so it can batch better but cannot
  move tessellation to the GPU; that is roughly what DVUI's `sdl3gpu` backend already gives.
- Gooey (GPUI-inspired Zig library): closest architecture, but it takes over `main` and the event loop,
  has compile-time element limits (at most 16,383), is Wayland-only on Linux (round1-libraries.md).
- Our own renderer plus our own widgets (Clay layout, SDF shaders, FreeType + HarfBuzz): GPUI-level
  rendering, but reimplements every DVUI widget, IME and accessibility.

## How to decide

Measure before choosing: frame time and CPU per frame on stress cases (10k visible items, long text,
many shadows, 120 Hz scrolling) for today's host, the same host on DVUI's `sdl3gpu` backend, and a
prototype of option 1. Choose option 2 only if option 1 cannot meet the target.
