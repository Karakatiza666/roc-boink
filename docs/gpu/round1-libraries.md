# Round 1: Zig GPU UI library for a Shpadoinkle desktop platform

Date: 2026-11-19. Machine: Linux x86_64, GNOME on Wayland (XWayland available), AMD Radeon 890M (RADV), Zig 0.17.0 from `tools/zig/zig`.
All clones are in `.tmp/gpu-libs/<name>/`. The proof of concept is in `.tmp/poc/dvui-tree/` (gitignored, not part of the repo).

## 1. Candidates (which repos)

| Name | Repository | Commit evaluated | License |
|---|---|---|---|
| Gooey | <https://github.com/duanebester/gooey> (v0.6.6) | `5131c3d`, 2026-11-18 | MIT |
| Knots | <https://github.com/knots-ui/knots> (v0.7.0). The old Codeberg repo `codeberg.org/shahwali/knots` is archived ([ziggit thread](https://ziggit.dev/t/knots-a-library-for-building-guis-with-zig/15244)) | `515ab56`, 2026-11-15 | MIT |
| DVUI | <https://github.com/david-vanderson/dvui> (0.6.0-dev) | `9fa2a3f1`, 2026-11-18 | MIT |
| Extra: Capy | <https://github.com/capy-ui/capy> | `fd77077`, 2025-12-25 | MPL-2.0 |
| Noted only: zigui | <https://github.com/ddalcu/zigui> | `ad0481f`, 2026-10-31 | MIT |

There was no name clash for these three: each name refers to only one Zig GPU UI library.

## 2. The short answer

**Recommendation: DVUI with its SDL3 backend.** The host keeps its own retained element tree, applies the host ops to it, and walks it once per frame. DVUI redraws only when something changes. Gooey is the runner-up: it has the best text and styling stack, but on Linux it is Wayland-only and draws no title bar on GNOME, it owns the main loop, and it has fixed compile-time budgets.

None of the three is retained-mode. All are immediate-mode, or "build a tree every frame" (Gooey, after GPUI and Clay). No Zig-native retained GPU toolkit exists. Capy is retained but uses native widgets, targets Zig 0.14.1, and has not changed since 2025-12. So the question is which immediate-mode library we can best drive from a retained tree. The proof of concept (section 5) shows that this is cheap when the host culls by viewport.

## 3. What I verified by building and running (not just reading)

Every build ran under `systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0 timeout 600`, with `TMPDIR=.tmp/tmp`. No build came close to the cap.

| | Gooey | Knots | DVUI |
|---|---|---|---|
| Builds with Zig 0.17.0, source unchanged | **Yes**. All 19 examples, Debug and ReleaseSmall (`zig build -Dskip-shader-compile=true`). `minimum_zig_version = "0.17.0"` | **Yes**. `examples/triangle`, Debug and ReleaseSmall. `minimum_zig_version = "0.17.0"`. The project "follows the Zig master branch" (README) | **Yes**. `sdl3-standalone` and `sdl3-app`, Debug and ReleaseSmall, plus my PoC in ReleaseFast. README: "Tested with Zig v0.17.0" (tag v0.5.0 is the 0.16 line) |
| Workarounds needed on this machine | The machine has no `-dev` packages, so there are no unversioned `.so` files. I made symlinks in `.tmp/syslibs/lib` and passed `--search-prefix` | The same, plus a stand-in `pkg-config` (`.tmp/bin/fake-pkg-config`) that points zig-wayland's scanner at a downloaded `wayland.xml` (1.24.0) and wayland-protocols 1.45. There is no `wayland-scanner` or `pkg-config` on the machine. One fetch failed once with `HttpConnectionClosing`, and `zig build --fetch=all` fixed it | None for SDL3: SDL3, FreeType and the rest are built from source. The default `zig build -l` without `-Dbackend=sdl3` fails because wio needs `wayland-scanner` |
| Ran a window | `gooey-counter` and `gooey-todo` ran without errors for 6 to 12 s. Log: `Selected GPU: AMD Radeon 890M Graphics (RADV STRIX1)`, `VulkanRenderer initialized`. **`WARNING: No decoration manager available - window will have no title bar!`** (GNOME has no xdg-decoration, and Gooey's client-side decorations are "not implemented", `src/platform/linux/window.zig:1059`) | `triangle` ran for 10 s without errors | `sdl3-standalone` ran under X11 (`SDL_VIDEO_DRIVER=x11`), and on Wayland with libdecor's cairo plugin. On Wayland with the default libdecor **gtk** plugin it aborted at start: `GLib-GIO-ERROR: Settings schema 'org.gnome.settings-daemon.plugins.xsettings' does not contain a key named 'antialiasing'`. This is a mismatch between the system libdecor-gtk and GSettings, not a DVUI bug, but our users can hit it (section 7) |
| Idle CPU | Total process CPU time stayed at `00:00:00` over 12 s; `%cpu` fell from 1.2 to 0.4 (averaged since start) | Total CPU time `00:00:00` over 10 s; `%cpu` fell from 5.4 to 2.2 (startup) | Total CPU time `00:00:00` over 8 s. The PoC made 34 frames in 8 s, driven only by its 4 Hz worker thread |
| ReleaseSmall binary | `gooey-counter` 583 KB, `gooey-todo` 685 KB. Links system FreeType, HarfBuzz and the rest dynamically | `triangle` 3.3 MB (includes the static AccessKit lib and an embedded font) | `sdl3-standalone` 11.8 MB (static SDL3, FreeType and tree-sitter, embedded fonts and the demo). `-Dtree-sitter=false` would drop tree-sitter |
| `ldd` (DT_NEEDED) | libvulkan, libwayland-client, libwayland-cursor, libfreetype, libharfbuzz, libfontconfig, libpng16, libdbus-1, libm, libc | libwayland-client, libwayland-cursor, libxkbcommon (+libffi), libm, libc. Vulkan is loaded at run time | **libm and libc only**. SDL3 dlopens X11, Wayland, GL and Vulkan |

Not verified: I took no screenshots and clicked or typed nothing in any window (no input automation). IME, clipboard, accessibility, HiDPI and macOS, Windows and web builds are **read from source and docs only**.

## 4. Comparison

Criteria in the order of the brief. Legend: ✔ yes, ~ partial, ✘ no. "(read)" means from source or docs, not run.

| Criterion | Gooey | Knots | DVUI |
|---|---|---|---|
| **1. Model** | Immediate (GPUI/Clay-like): `render(cx)` rebuilds the whole element tree on each requested frame. Retained only for per-key state (`cx.retain`) (read, `readme.md` "Render with Cx") | Immediate: `frame(view, *ui.Frame)` each frame. Components have `open`/`close`, so a runtime walk is easy. **Built-in culling** of offscreen elements (`src/ui/UI.zig:100`) (read) | Immediate: widget functions each frame, with a retained per-id data store. Every input event is processed, even at low frame rates (README "Handling All Events"). Verified with a runtime tree (section 5) |
| Driving it from our retained tree | ~ Possible: a recursive component `Node{idx}` with slice children, handlers `cx.on(State.dispatch, .{.arg = node})` (arg is at most 8 bytes). But `gooey.App(State, render, config)` is comptime, and **budgets are fixed at compile time**: `element_count_frame_max` is 512 (`.nano`) to 16,383 (`.large`), indexes are u16 (`src/core/limits.zig:1270-1302`). Overflow panics. Hidden scroll rows still count | ✔ Embedding API `ui.Context.beginFrame/endFrame`, with output `render.Packet`, cursor, text-input session and clipboard effects (README "Embedding"). Keys are runtime values | ✔ Verified: `dvui.box/labelNoFmt/button/textEntry(@src(), …, .{ .id_extra = node_id })` called from a runtime walk. Patches from a click or a thread show on the next frame |
| **2. Text shaping** | ✔ Best: HarfBuzz, FreeType and Fontconfig on Linux, CoreText on macOS, DirectWrite on Windows. Complex scripts work (read) | ~ Own shaper. Simple scripts work (ligatures, kerning, marks, fallback, COLRv0). No complex scripts, no bidi (README "Known limitations") | ~ FreeType or stb_truetype rasterizing, **no shaper** (no HarfBuzz): no ligatures or complex scripts (read, `src/Font.zig`) |
| Text input | ✔ TextInput, TextArea, CodeEditor. IME via text-input-v3 on Wayland, plus selection, undo and clipboard. Text buffers are bounded by the budget | ✔ TextInput and TextArea. IME on every platform (text-input-v3 and xkb compose on Wayland), clipboard and paste | ✔ Single-line and multi-line entry, selection, clipboard, touch handles. IME through SDL (`SDL_SetTextInputArea`, `SDL_EVENT_TEXT_EDITING`, `src/backends/sdl.zig:888,1794`) |
| Layout | ✔ Flexbox-style (`direction`, `grow`, `fit`, `percent`, `gap`, `padding`, `alignment`, min and max), layers, popovers | ✔ Flex-like (`direction`, `align`, `justify`, `gap`, `padding`, `overflow`, `position`) **plus grid** (`src/style/Style.zig`) | ~ Box with gravity and expand, plus `FlexBoxWidget`, `GridWidget`, panes. Less CSS-like |
| Scrolling | ✔ `.scroll`, anchoring, `scrollTo`, virtual List | ✔ Scroll containers, virtual list | ✔ `scrollArea` with app-owned `ScrollInfo` (used for culling in the PoC) |
| Styling | ✔ Background, border, corner radius, **shadow**, opacity, themes | ~ Background, border, radius, opacity, backdrop material, transitions. No shadow (grep finds none) | ✔ Colors and gradients, border, corners, **box shadow** (`src/Options.zig:110`), themes |
| Images, SVG and vector | ✔ Images (png, workers) and **SVG** (`Painter.svg`) | ~ Images and a Canvas for paths. **No SVG** | ~ Images (stb_image). SVG only through TinyVG (`svg2tvg`). Paths API |
| Accessibility | ~ VoiceOver, UIA, ARIA. **None on Linux** | ✔ AccessKit on macOS, Windows **and Linux** | ✔ AccessKit (opt in with `-Daccesskit`), Linux included |
| HiDPI, focus | ✔ Fractional scale, Tab focus, keymaps | ✔ Content scale, focus | ✔ Content scale, Tab focus, focus groups |
| **3. Who owns the loop** | ✘ **Gooey does** (`pub const main = App.main`). The loop is fixed in `src/platform/linux/core_host.zig` (two eventfds, poll) | ✔ Either. `App.start` owns it, or the host owns the window with `Window.waitEvents/postEmptyEvent` and the embedding API | ✔ Either. `dvui.App` owns it, or the host does (the `*-standalone` examples, as in the PoC) |
| Wakeups from threads, fds, timers | ~ Only through **jobs**: a fixed pool (`events.job_count_max`), fixed-size `Input` and `Result` with no pointers, and `job.post` wakes the loop. No API for foreign fds or timers; `cx.requestRenderAfter(ms)` serves as a timer | ✔ `App.dispatch` runs work on `std.Io` concurrency and wakes on completion. `Window.postEmptyEvent` uses a wake pipe in the Wayland backend (`src/window/backend/wayland/root.zig:702`) | ✔ `dvui.refresh(win, …)` from any thread calls `SDL_PushEvent`. `beginWait/waitTime` sleep until an event, timer or animation. **Verified** with a worker thread |
| Redraw only on demand | ✔ (verified) | ✔ (verified idle) | ✔ (verified: 34 frames in 8 s) |
| **4. Linux** | Wayland only, **no X11**, no client-side decorations (no title bar on GNOME, verified). Vulkan, a CPU fallback, fbdev | Wayland only, no X11. App-drawn `TitleBar` component and hit regions. Vulkan 1.3 or WebGPU | **X11 and Wayland** through SDL3 (verified both) |
| macOS, Windows | Metal; Vulkan or DX11 | WebGPU or Vulkan (MoltenVK); Vulkan or WebGPU | SDL3 (also DX11, GLFW, raylib, wio backends) |
| Web | WebGPU (bonus) | WebGPU, with threads under COOP/COEP | WebGL (own `web` backend), live demo online |
| **5. Activity** | 1,271 commits since 2025-12-06, 860 since 2026-08-19, 8 authors, one main author (Duane Bester). Very active, with an approved "core contract" and CI | 218 commits on GitHub since 2026-04-16, 55 since 2026-08-19, 4 authors (one person). Youngest | 4,360 commits since 2022-05, 345 since 2026-08-19, **105 authors**. Several shipped apps (README "Featured Projects") |
| API stability | API still changing (v0.6.x), `api_check.zig` guards the public surface | Pre-1.0, follows Zig master | Pre-1.0, but long-lived. One tag per Zig release |
| Dependencies | No Zig packages; 8 system libraries (above) | Lazy: vulkan-zig, zig-wayland (needs scanner and protocols at build time), AccessKit (prebuilt Rust static lib), wgpu-native for WebGPU | Many lazy packages. For SDL3: SDL3 from source, FreeType, svg2tvg, translate-c, tree-sitter (optional), AccessKit (optional) |
| **6. Roc host** | Hardest: 8 or more `.so` inputs for the Roc link, comptime `App` generates `main` | Medium: 3 `.so` inputs, or patch them to dlopen | **Easiest**: the static host needs only libc and libm |

## 5. Proof of concept: DVUI driven from a retained tree (verified)

`.tmp/poc/dvui-tree/src/main.zig`, about 250 lines:

- A host-owned node tree (`vbox`, `hbox`, `scroll`, `text`, `button`, `entry`) built once, like a mounted template.
- Per frame: apply queued patches (as the TEXT op would), `win.begin`, `walk(root)`, `win.end`, then `waitTime` and `waitEventTimeout`. No "Roc work" runs per frame; only cached strings are read.
- A worker thread queues a patch every 250 ms and wakes the GUI thread with `dvui.refresh(win, @src(), null)`. This stands in for HTTP and websocket replies.
- Widget identity is `@src()` plus `.id_extra = node_id`, so focus, text-entry state and scroll survive between frames.

Results (ReleaseFast, X11 through XWayland, 640x480, 34 frames in 8 s in each run):

| Rows (nodes) | No culling: average / max frame | Host culls by viewport: average / max frame |
|---|---|---|
| 200 (608) | 1.76 ms / 6.5 ms | - |
| 2,000 (6,008) | 9.4 ms / 13.6 ms | 1.06 ms / 5.7 ms |
| 10,000 (30,008) | 41.7 ms / 59.7 ms | 1.08 ms / 3.8 ms |
| 100,000 (300,008) | - | 3.2 ms / 5.6 ms (the PoC still counts every sibling; an O(1) slot length removes this) |

Wayland run with the cairo libdecor plugin (`LIBDECOR_PLUGIN_DIR`): 0.97 ms average with culling.

**Conclusion for criterion 1.** An immediate-mode library costs O(nodes walked) per *redraw*. It costs nothing per *update*: the fine-grained part of Shpadoinkle, which calls only the affected holes and writes only the changed cells, stays entirely in the host. The library only re-reads cells that are already computed. Without culling, DVUI costs about 1.4 µs per node, so a 30k-node page is too slow. With host culling of `each` lists (the host knows the slot, its length and the row height from the last frame), the cost is flat. The same approach would work for Gooey and Knots. Knots already culls by itself, and Gooey would need it to stay inside its budget.

Is a true retained library better? There is none in Zig. Building one ourselves (layout, text, IME, accessibility) is exactly the "nanoui-style" work the brief rules out. Walking a retained tree into an immediate-mode library is less work, and once lists are culled it is fast enough: about 1 ms per frame, and frames happen only on events.

## 6. Why DVUI over Gooey and Knots

1. **Loop and concurrency (criterion 3).** We must own the loop to multiplex HTTP, websockets, timers and stdio. DVUI's standalone mode and thread-safe `dvui.refresh` do this today (verified). Gooey forces its own `main` and an executor with a fixed job pool; adapting it means forking `core_host.zig`. Knots also allows host ownership, but it is younger.
2. **Linux reach (criterion 4).** DVUI runs on X11 and Wayland. Gooey and Knots are Wayland-only, and Gooey shows **no title bar on GNOME**, the desktop of this machine (verified warning).
3. **Maturity (criterion 5).** DVUI has 4.5 years of history, 105 contributors and shipped apps. The other two are mostly single-author projects, 7 and 11 months old.
4. **Roc linking (criterion 6).** With SDL3 linked statically, the host archive needs only libc and libm, so the Roc `x64glibc` target stays as simple as Roc's own (`Scrt1.o, crti.o, libhost.a, app, crtn.o, libc.so`; roc `test/int/platform/main.roc:21`).
5. **Features (criterion 2).** DVUI is good enough: text entry with IME, scrolling, shadows, borders, corners, images, accessibility on Linux, HiDPI and focus. Its gaps are real but bounded (section 7). Gooey wins on text shaping, CSS-like flex and SVG, and loses on everything above.

When to choose Gooey instead: if complex-script text and CSS-like styling become the top need, and we accept Wayland-only Linux, implementing client-side decorations, and a fork of its loop. Knots is the one to watch: it has the cleanest embedding API, its own culling and AccessKit, and it may become the best fit in a year.

## 7. Risks of DVUI

| Risk | Mitigation |
|---|---|
| No text shaping (no HarfBuzz): no ligatures, Arabic or Indic; bidi is unclear | Accept for v1 (Latin, CJK and emoji fallback depend on fonts). Later: vendor HarfBuzz in DVUI's font path, or upstream it |
| Layout is not CSS flex. `FlexBoxWidget` is limited | The new frontend package defines a small layout vocabulary (row, column, grow, gap, padding, align) that maps onto DVUI boxes with gravity and expand. Start with that subset |
| Per-frame walk is O(nodes) without culling (measured 1.4 µs per node) | The host culls `each` slots by viewport (as in the PoC). Later, `CacheWidget` (caches a subtree as a texture) for static regions |
| Immediate-mode identity: ids come from `@src()` plus `id_extra` | Use the host node handle (20-bit index plus generation) as `id_extra`. A reused slot then gets a fresh id, so state does not leak |
| libdecor-gtk aborts on some GNOME installs (seen here) | The host sets `LIBDECOR_PLUGIN_DIR` to prefer cairo, or the SDL hint for X11, or catches it at start. Report it upstream |
| Large dependency tree (SDL3 C sources, FreeType, translate-c, svg2tvg). ReleaseSmall demo is 11.8 MB | Build with `-Dtree-sitter=false`, without demos, and strip. SDL3 is mature and well supported |
| Zig version churn: DVUI moves to each Zig release (0.16 lives on tag v0.5.0) | Pin a DVUI commit in `build.zig.zon`, next to the pinned Zig 0.17.0 |
| The block host is wasm32-only today (`build.zig:44-93`, `addObject` to `host.wasm`) | New target `x64glibc`: build the host as a static library (`libhost.a`) with DVUI and SDL3. GPU drivers need glibc and dlopen, so there is no musl target |

## 8. How the host would drive DVUI

```
            main thread (owns Roc, DVUI, SDL)                          worker threads
 ┌────────────────────────────────────────────────────────┐   ┌──────────────────────────┐
 │ start: roc_init, roc_view -> ops -> compile.zig        │   │ HTTP(S) client tasks     │
 │        -> templates -> mount root block                │   │ websocket connections    │
 │        -> NodeTree (retained, host memory)             │   │ timers (or SDL timers)   │
 │ loop:                                                  │   │ stdin reader             │
 │   drain completion queue -> reply_* -> Roc act/reply   │◀──│ push(Completion) + wake  │
 │      -> refresh holes (4.6) -> ops -> NodeTree patch   │   │  = dvui.refresh(win)     │
 │   if dirty or event: win.begin; addAllEvents           │   │    (SDL_PushEvent)       │
 │      walk(NodeTree) -> dvui widgets (culled lists)     │   └──────────────────────────┘
 │      widget results (click, text change) -> dispatch() │
 │   win.end; wait = waitTime(); waitEventTimeout(wait)   │
 └────────────────────────────────────────────────────────┘
```

- **Retained tree to library.** The existing host already turns a write into ops: `TEXT`, `ATTR`, `PROP`, `BOOL`, `MOVE`, `REMOVE`, `TEMPLATE`, `CLONE` (`platforms/shpadoinkle/host/ops.zig`). On desktop these ops patch a `NodeTree` in host memory instead of going to `runtime.js`: kind, style record, text cell, handler list, children. `compile.zig` and `keyed.zig` are reused unchanged. The frame walk maps each node to one DVUI call, with `id_extra` set to the node handle.
- **Library to Roc.** A widget's result in the walk is a click, a changed text-entry buffer, focus, a key, or a scroll. Each queues `(block, handler, data)`. After the walk, the host runs `dispatch`, exactly as for a DOM event. Holes update cells, ops patch the tree, and the host calls `dvui.refresh(null, …)` for one more frame. Roc runs only on the main thread, because refcounts are not atomic.
- **Event loop and wakeups.** The main thread blocks in `waitEventTimeout(win.waitTime(...))`. Worker threads own the sockets (std.Io or plain threads), push a completion record into a mutex-guarded queue, and call `dvui.refresh(win, …)`. Timers are workers, or a deadline folded into the wait time. With no events, no completions and no animation, the process sleeps (idle CPU = 0, verified).
- **Concurrency primitive.** This is unchanged from the block platform's `Ctx`/`Await` design (later rounds). Natively, `Await` can suspend a task on its own stack instead of using JSPI.
- **Frontend package.** A new `packages/gpu` (next to `packages/html`) gives typed element constructors (`col`, `row`, `text`, `button`, `input`, `image`, `scroll`, `each`) and a style record that lowers to the same `Template.Op` codes. Template lowering and `core` stay shared.
- **Build.** The `x64glibc` platform target is `Scrt1.o, crti.o, libhost.a, app, crtn.o, libc.so` (plus libm). `libhost.a` comes from a new `build.zig` step that adds DVUI as a pinned package dependency with `.backend = .sdl3`, `-Dtree-sitter=false`, ReleaseSmall.

## 9. Briefly: other candidates

- **Capy** (capy-ui/capy): the only retained-mode Zig UI. It wraps native widgets (GTK, Win32, Cocoa), not the GPU. Its README says it targets **Zig 0.14.1**, and the last commit is 2025-12-25. Porting to 0.17 means two major std I/O changes. It is a poor fit (not GPU, stale), but it is the only option with a real patchable node tree.
- **zigui** (ddalcu/zigui): a SwiftUI-like pure-Zig renderer (SDL3 GPU with a software fallback), `minimum_zig_version = 0.17.0`, pre-alpha. Not evaluated further.

## Sources

- Gooey: `.tmp/gpu-libs/gooey/readme.md` (sections Render, Handlers and Effects, Background work, Linux), `src/core/limits.zig:1254-1302`, `src/platform/linux/core_host.zig`, `src/platform/linux/window.zig:1059`, `docs/v0.4.0-core-contract.md`
- Knots: `.tmp/gpu-libs/knots/README.md`, `src/App.zig:141-298`, `src/CompletionQueue.zig`, `src/window/Window.zig`, `src/window/backend/wayland/root.zig:662-702`, `src/ui/Frame.zig:135`, `src/ui/UI.zig:100`, `src/style/Style.zig`; <https://ziggit.dev/t/knots-a-library-for-building-guis-with-zig/15244>
- DVUI: `.tmp/gpu-libs/dvui/README.md` (Design, FPS-Throttling), `src/dvui.zig:1081` (`refresh`), `src/backends/sdl.zig:772` (`SDL_PushEvent`), `:888`, `:1794`, `src/Options.zig:93,110`, `src/widgets/`
- Roc linking: `~/dev/Karakatiza666/roc/test/int/platform/main.roc:21`, `src/cli/linker.zig:700-735`
- This repo: `build.zig:44-93`, `docs/ROC_SHPADOINKLE_WITH_SIGNALS.md` sections 4 and 6, `platforms/shpadoinkle/host/`
