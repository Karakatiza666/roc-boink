# Blitz spike: measurements for the new desktop platform

Status: spike record, 2026-11-21. Companion to `blitz-design.md`. All numbers **[measured]** on this
machine (24 cores, Linux, Wayland session with XWayland), release builds, unless marked otherwise.

The spike lives in `.tmp/blitz-spike/` (not committed):

| Path | What |
|---|---|
| `blitz-src/` | Blitz `main` at `6636442` (2026-11-20, 220 commits after `v0.3.0-beta.4`) |
| `spike/src/main.rs` | headless: build a `blitz-dom` document, resolve, dump rects, paint with `vello_cpu` to PNG, synthesize clicks, typing and IME, a 1k and a 10k-row list built through `DocumentMutator` |
| `spike/src/bin/window.rs` | our own winit 0.31 loop (no `blitz-shell`), Vello on wgpu, startup and idle CPU |
| `zlink/` | a Zig static library linked into a Rust binary through `build.rs`, with a callback into Rust, a Zig panic routed to Rust, and a corosensei fiber that parks inside Zig frames |
| `out/` | `todos.png`, `todos-dark.png`, `todos-typed.png`, `list10k.png`, `todos-rects.txt`, `report.txt` |
| `env.sh` | `CARGO_HOME`, `CARGO_TARGET_DIR`, `TMPDIR` under `.tmp/` |

Every build ran as `systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 cargo build -j6`.
No job hit its cap.

## 1. Build

| | Result |
|---|---|
| First blocker | `yeslogic-fontconfig-sys` needs `pkg-config` and fontconfig headers; this machine has neither. Fixed by enabling `fontique/fontconfig-dlopen` (dlopen `libfontconfig.so.1` at run time). The host must set this feature. |
| Clean build, both binaries, `release` (opt 3, no LTO) | **1 min 53 s wall**, 10 min 41 s CPU, `-j6` |
| Clean build, `small` profile (opt `s`, fat LTO, 1 CGU, strip) | **2 min 47 s wall**, 8 min CPU |
| Incremental rebuild of the spike crate | 1.5–3 s |
| Target directory | 2.3 GB |
| Pin | Blitz `main` uses a git `taffy` rev and `winit =0.31.0-beta.4`; path deps into the checkout behave like a `[patch]` git pin. Crates.io `0.3.0-beta.4` (2026-10-16) lacks the IME preedit work. |

## 2. Binary size (stripped)

| Binary | `release` | `small` (opt s, LTO) |
|---|---|---|
| headless (`blitz-dom`, `blitz-html`, `blitz-paint`, `vello_cpu`, `png`) | 16.1 MB | **10.4 MB** |
| window (+ winit, wgpu, Vello GPU, sctk-adwaita) | 24.1 MB | **15.6 MB** |
| `zlink` (Zig lib + Rust + corosensei) | 0.39 MB | – |

`ldd window`: only `libc`, `libm`, `libgcc_s`. Wayland, X11, xkbcommon, Vulkan/GL and fontconfig are
all `dlopen`ed.

## 3. Layout and paint: the Tailwind todos page

Input: `examples/dvui/tailwind/todos.html` with `tw.css` (Tailwind v4.3.5 output, 10 KB) inlined as a
`<style>` (embedded asset, no net provider). Viewport 480×640 at scale 1.

| Step | Time |
|---|---|
| parse HTML + build document (cold process: Stylo statics, font database) | 27–49 ms |
| first `resolve` (style + layout) | 5.7–9.3 ms |
| first paint + raster (`vello_cpu`, 480×640) | 2.0–2.2 ms |
| process start → first CPU frame buffer | **35–60 ms** |
| toggle `.dark` on `:root` + `resolve`, median | 0.08–0.19 ms |
| paint + raster, steady, median | 0.96–1.5 ms |

The PNGs match the DVUI and Chromium screenshots by eye: Tailwind v4 (`@layer`, `oklch`, `color-mix`,
custom properties, `group-hover`, the `dark` variant through `:where(.dark, .dark *)`) all apply. Two
visual gaps: the input's `placeholder` text is not painted, and `accent-color` (`accent-primary`) is
ignored on the checkbox (it paints black). Rect dump (`todos-rects.txt`) gives every element's
border box; e.g. the input is `[16,16 361.6×34]`, the button `[385.6,16 78.4×34]`.

## 4. Large lists (no culling)

Rows are built the way the engine would build them: one prototype row
(`div > input[type=checkbox] + span > text + button`, Tailwind classes), then per row
`deep_clone_node` + `node_at_path(row, [1, 0])` + `set_node_text`, then one `append_children`.

| | 1,000 rows | 10,000 rows |
|---|---|---|
| build rows (clone + path + set text) | 1.1 ms | 12–16 ms |
| first `resolve` | 25 ms | **278–328 ms** (style 12, construct 7, pconstruct 136, layout 111) |
| paint + raster of the viewport | 1.1–1.6 ms | 1.3–1.9 ms (paint is culled to the viewport) |
| set one text + `resolve` | 0.45 ms | **15.6–19 ms** |
| set one row's class + `resolve` | 0.29 ms | 14.6 ms |
| `resolve` with **no change** | 0.3 ms | **14–17 ms** (layout 13–15, construct 3) |
| scroll + `resolve` + paint | 1.5 ms | 16 ms |

Finding: `resolve` costs O(children) even when nothing changed. Phase times
(`blitz-dom/log-phase-times`) show layout re-walking the 10k-child flex column (13–15 ms) and inline
box construction (3 ms) on every call. So: (a) the host calls `resolve` only when ops were applied
or input arrived, and (b) lists above about 2,000 rows need culling in the engine. An upstream fix
(skip layout of clean subtrees at the root) is worth filing.

## 5. Window, first frame, idle

`window.rs`: winit 0.31.0-beta.4 `run_app`, `VelloWindowRenderer` (Vello on wgpu), document built
before the loop, `ControlFlow::Wait`, exits 3 s after the first frame.

| | Wayland (GNOME) | X11 (XWayland) |
|---|---|---|
| document built | 17 ms | 17 ms |
| window created | 63–93 ms | 63 ms |
| wgpu device + surface (`resume`) | 29–38 ms (129 ms on the first cold run) | 27–34 ms |
| frame 1: resolve / paint + submit | 5.5–9.8 ms / 24–33 ms | 5–9 ms / 18–29 ms |
| **process start → first frame presented** | **152–167 ms** (257 ms cold) | **130–146 ms** |
| later frames: paint + submit | 4.7–10 ms | 2.5–3.9 ms |
| **idle CPU**, 3 s, no input | **0–10 ms** (2 frames: initial + resize) | **0 ms** (1 frame) |

The pointer moving over the window makes frames (one per move, as expected); with no input there
are none. Wayland decorations: winit's default `wayland-csd-adwaita` draws client-side decorations
through sctk-adwaita when the compositor (GNOME) does not offer xdg-decoration.

## 6. Typing and IME

Synthesized through `EventDriver::handle_ui_event` with our own `EventHandler` (no `blitz-shell`):

- click on the input → `focus`, the input is the focused node;
- `KeyDown` m, i, l, k → four `input` events with values `m`, `mi`, `mil`, `milk`;
- Backspace → `input("mil")`;
- `Ime(Enabled)`, `Ime(Preedit("にほん"))`, `Ime(Preedit("日本"))`, `Ime(Commit("日本"))` →
  a `composition` event and `input("mil日本")`; the final value is **`"mil日本"`**, painted with
  the caret (`todos-typed.png`, CJK glyphs from a system fallback font).
- A click on the button gives `pointerdown mousedown pointerup mouseup click`, then `blur`/`focusout` of the input.

How IME reaches Blitz (read in the code, and seen live: the window received `Ime(Enabled)`):

1. winit `WindowEvent::Ime(Ime::{Enabled, Preedit(text, cursor), Commit, DeleteSurrounding, Disabled})`.
2. The host converts it 1:1 to `UiEvent::Ime(BlitzImeEvent::…)` (blitz-shell's
   `winit_ime_to_blitz` is `pub(crate)`; we copy its 15 lines).
3. `blitz-dom` (`node/text.rs` `apply_ime_event`) edits the focused input's Parley `PlainEditor`;
   preedit is underlined (upstream test `ime_preedit_underline.rs`).
4. Blitz asks the shell through `ShellProvider::set_ime_enabled(bool)` and
   `set_ime_cursor_area(x, y, w, h)` (commit `7fc9ee3`: enabled when a focused text input is
   built). The host implements `ShellProvider` and forwards both to
   `Window::request_ime_update(ImeRequest::Enable/Update/Disable)`.

Not tested here: a real input method (fcitx5/ibus) end to end. That is milestone M2's manual check.

## 7. Zig engine inside a Rust binary (`zlink/`)

`build.rs` runs the pinned `tools/zig/zig build-lib -static -fPIC -fcompiler-rt -lc -OReleaseSafe
-target x86_64-linux-gnu`, then `rustc-link-lib=static=boink_engine`.

| Check | Result |
|---|---|
| Zig state in `std.heap.c_allocator`, 1,000 calls Zig → Rust callback | works |
| `-fno-compiler-rt` | **link fails**: Zig code references `__zig_probe_stack`, which Rust's `compiler_builtins` does not define |
| `-fcompiler-rt` | links; Zig's compiler-rt symbols are **weak** (461 `W`), so no duplicate-symbol clash with Rust's `compiler_builtins`; after `--gc-sections` the winners are local |
| Zig panic (bounds check in ReleaseSafe) | goes through `pub const panic = std.debug.FullPanic(fatal)` to Rust's `boink_host_fatal`, which prints `[host] fatal in engine: index out of bounds: index 1000000, len 1006` and aborts |
| corosensei fiber (256 KiB) runs Zig, Zig calls Rust, Rust suspends the fiber **inside the Zig frames** | works; the main stack then abandons it with `force_reset()` (no unwinding, `panic = "abort"`) and drops it |
| Rust fat LTO | does not see Zig objects (plain native code), as intended |

## 8. Reproduce

```sh
cd .tmp/blitz-spike/spike && . ../env.sh
systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 cargo build --release -j6 --features window
../target/release/blitz-spike ../out      # headless numbers, PNGs, rects
../target/release/window                   # window; add --stay to type by hand
cd ../zlink && cargo build --release -j6 && ../target/release/zlink [--oob]
```
