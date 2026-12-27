# The desktop platform on Blitz: design

Status: design, 2026-11-21. Implementation agents build from this file. Measurements are in
`blitz-spike.md` (the spike is under `.tmp/blitz-spike/`).

Current form (2026-12-09): the platform is one file, `platforms/blitz/main.roc`, with `main : App(Model)`.
An app writes `main = App.{ init!, view }`, adding `ops` and `keep` when it has them. The
platform reads `main.?ops`, `main.?keep` and `main.?dev`, and dev mode is in the one host
(`host/src/devimpl.rs`), linked only when `main` has the field `dev` (`boink dev` writes it).
The `ops.roc`, `keep.roc`, `ops_keep.roc`, `ops_dev.roc` and `ops_keep_dev.roc` flavor files,
the dev host, `BOINK_FLAVOR`, `BOINK_DEV_KEEP` and `BOINK_DEV_HOST` described below are the
history of the design; see `docs/BUILD_FLAVORS.md` 2.2.

Evidence labels: **[measured]** run here; **[source]** read in the named code or docs;
**[inferred]** reasoning, not checked; **[decided]** a decision by the user.

---

## 0. Decisions at a glance

| Question | Decision |
|---|---|
| Renderer | `blitz-dom` (Stylo, Taffy, Parley) + `blitz-paint` + Vello on wgpu; AccessKit on [decided] |
| Frontend | `packages/html`, the web's frontend, unchanged in its API. Desktop-only things are platform modules and one custom element (`boink-window`) [decided] |
| Host language | **Rust** for everything except the engine [decided] |
| Engine | **The one Zig engine `hostlib/engine`, linked into the Rust host as a static library**, with a new native adapter (`H`) that writes an op buffer [decided; the integration is designed in 2 and prototyped in `zlink/`] |
| Roc calls | The engine keeps its own Roc calls (holes, handlers, branches, gates, task write compute and commit) in Zig. Rust owns the Roc runtime symbols, every hosted function, and the calls of task bodies (2.3) |
| Engine → DOM | **An op buffer**, not per-op callbacks. Zig never calls Rust to touch the DOM; Rust applies the buffer to `blitz-dom` on the main stack after the engine returns (2.4) |
| Blitz version | `main`, pinned to a git rev with `[patch.crates-io]`/git deps; our fixes are small patches meant for upstream PRs. No `blitz-shell`, no `blitz-net` (3.1) |
| Windowing | **winit 0.31** (the version Blitz pins), our own `ApplicationHandler`; CSD on Wayland through winit's `sctk-adwaita` (5) |
| Fibers | **corosensei**, 256 KiB stacks with a guard page, `panic = "abort"`, abandon with `force_reset` [measured in `zlink/`] (4) |
| IO | Threads, no tokio: `ureq` 3 + `rustls` for HTTP(S), `tungstenite` + `rustls` for WebSockets, one completion queue woken through winit's `EventLoopProxy` (6) |
| Platform API | The web platform's `Task` and `WebSocket` plus the DVUI platform's `Args`, `Clipboard`, `Desktop`, `File`, `Process`, `Timer`, and a new `Window` module (7) |
| Large lists | `resolve` was O(children) even when nothing changed (14–17 ms at 10k rows [measured]): culling in the engine, and the host resolves only after changes (8.4). Since the perf pass (12) a resolve costs the change's path and its siblings (patches 0016–0018) |
| Tests | Engine tests stay in Zig. The host is tested from Rust: headless `blitz-dom` rect goldens, `vello_cpu` pixel goldens with a bundled font, a scripted input driver with today's script vocabulary, AT-SPI through `atspi.py` (9) |

---

## 1. Architecture

```
                 app.roc  (init!, view : View(Model) from packages/html)
                    |  packages/core (View, Ctx, Io, Template)   platform .roc modules
                    v
  +---------------- Roc code (one thread: the main thread; tasks on fibers) ----------------+
  |  provided: roc_init, roc_view, roc_render, roc_inspect, roc_drop_*                      |
  |  hosted:   roc_call, roc_write, roc_model, roc_env, roc_start, roc_cancel_key,           |
  |            roc_spawn, roc_join, roc_take, roc_first, roc_scope_open/close, roc_ws        |
  +---------^-----------------------------------------^-------------------------------------+
            | holes, handlers, branches, gates,       | task bodies, take thunks
            | task-write boxes (callErased)           | (RustGlue call helpers)
  +---------+-----------------+        C ABI        +-+---------------------------------------+
  | libboink_engine.a  (Zig)    | <-----------------> | desktop host  (Rust, staticlib)          |
  |  hostlib/engine (shared   |  boink_engine_* (~16) |  roc runtime symbols, hosted functions   |
  |  with the web host)       |  boink_host_*   (3)   |  scheduler + corosensei fibers           |
  |  native adapter H:        |                     |  completion queue, IO threads            |
  |  op buffer, Roc glue      |  op buffer (read    |  op applier -> blitz-dom documents       |
  |  (ZigGlue)                |  by Rust after each |  event router (EventHandler)             |
  +---------------------------+  engine call)       |  winit loop, Vello/wgpu, AccessKit       |
                                                    +------------------------------------------+
```

One loop turn on the main thread (5.2 has the details):

1. winit delivers window events. The host converts them to Blitz `UiEvent`s and runs Blitz's
   `EventDriver` with our `EventHandler`, which **records** `(block, handler, data)` and calls no Roc.
2. `about_to_wait`: drain the completion queue and due timers; dispatch the recorded events through
   the engine (Roc handlers on the main stack); resume runnable fibers (8 ms budget, R13).
3. Apply the op buffer to the `blitz-dom` documents in one `mutate()` per document; fire `task`
   subscriptions; `resolve` the documents that changed; `request_redraw`.
4. `RedrawRequested`: `paint_scene` into Vello and present.
5. `ControlFlow::WaitUntil(next timer)` or `Wait`. An IO completion wakes the loop through
   `EventLoopProxy::wake_up()`. Idle is zero CPU [measured: 0–10 ms over 3 s].

---

## 2. The engine: one Zig engine inside the Rust host

### 2.1 Where the engine calls Roc today [source: `hostlib/engine/engine.zig`]

`Engine(H)` reaches Roc only through `H`:

| Call | Where | What |
|---|---|---|
| `H.callErased(hole, &str, &CallArg)` | refresh of a block's cells | a text, attr, prop, bool or style hole: `Template.Call(Model) -> Str` |
| `H.callErased(keys, &list, &CallArg)` | `each`, `keyed` reconcile | the item keys |
| `H.callErased(act, &model, &CallArg)` | `runActs` (dispatch) | a handler: the new model box |
| `H.callErased(branch, &tmpl, &key)` | `switch` | the template of a branch (compiled once per key) |
| `H.callErased(gate, &bools, &PairArg)` | gated parts | `each_eq`/`focus_eq` gates |
| `H.box`, `H.increfModel`, `H.rocStr`, `H.dropStr`, `H.dropKeys`, `H.roc_host` | throughout | refcounts and strings |

Plus the host side of the engine (the web's `host.zig`, the DVUI `engine/engine.zig`) calls
`roc_init`, `roc_view`, `roc_render`, keeps the model before a write for the gates, and computes and
commits task writes (`taskWriteCompute` on the task's fiber, then the refresh on the main stack
through `callOnMain`, DVUI `tasks.zig:1396`).

### 2.2 The split: the Roc ABI of the engine stays in Zig

Two options were possible:

- **A. The engine calls back into Rust for every Roc call** (`H.callErased` is an `extern "C"` into
  Rust, which calls the erased callable). Every hole read during a refresh crosses the boundary twice.
  It buys nothing: calling an erased callable is a function pointer call with a `RocHost` pointer
  (`roc.zig` `callErased`, 6 lines), and Zig already has typed glue for it.
- **B. The engine calls Roc itself** with ZigGlue-generated types; Rust owns everything else.

**Pick B.** The engine's Roc surface is the Template ABI (ops, `Call`, `Pair`, model boxes), which only
the engine reads. Rust never needs those layouts. Both glues are generated from the same platform
`main.roc` by the same compiler, so they agree by construction:

- `platforms/blitz/engine/roc_platform_abi.zig` from `ZigGlue.roc` (as today for the web and DVUI hosts),
- `platforms/blitz/host/src/roc_platform_abi.rs` from `RustGlue.roc` (basic-cli 0.28.x does this).

Glue scripts must come from the pinned compiler's source (`roc-up1115` is
`f25da45`, matching `tools/roc/roc`); `zig-out/roc-src` is from 2026-10-11 and its erased-callable
payload differs (2 words, not 4) [measured: grep of both `RustGlue.roc` files]. Pin the glue script
next to the compiler and regenerate both glues in one build step.

Symbol ownership:

| Symbols | Defined by |
|---|---|
| `roc_alloc`, `roc_realloc`, `roc_dealloc`, `roc_dbg`, `roc_expect_failed`, `roc_crashed` | Rust |
| hosted functions (`roc_call`, `roc_write`, …) | Rust |
| provided functions (`roc_init`, `roc_view`, `roc_render`, `roc_inspect`, `roc_drop_*`) | the app object; called by Zig (`init`, `view`, `render`, drops of template values) and by Rust (`inspect`, drops of its own values) |
| `boink_engine_*` | Zig |
| `boink_host_fatal`, `boink_host_on_free`, `boink_host_log` | Rust |

The `RocHost` context (allocator and crash callbacks used by glue helpers) is a Rust static; Zig gets
its address in `boink_engine_init` and treats it as the ZigGlue `RocHost` (same `extern struct`
layout; both glues assert size and offsets).

### 2.3 The C surface

Zig exports (mutating entries are main-stack only and not reentrant; the adapter asserts both):

| Function | Role |
|---|---|
| `boink_engine_init(roc_host, flags)` | debug and check flags |
| `boink_engine_start(flags_ptr, flags_len)` | `roc_init`, `roc_view`, compile, mount the root block; ops in the buffer |
| `boink_engine_dispatch(block, handler, data_ptr, data_len) -> u32` | `runActs` (Roc handlers); 1 if ops were written |
| `boink_engine_fire(block, sub, data_ptr, data_len) -> u32` | a subscription fires |
| `boink_engine_write_compute(block, box, *out) -> bool` | **on the task's fiber**: run the task's write box (a crash abandons the task, R14) |
| `boink_engine_write_commit(block, out)` | on the main stack (`callOnMain`): install the model, refresh, ops |
| `boink_engine_defer_apply(anchor, box)` | R8 defers, main stack |
| `boink_engine_model(block) -> RocBox`, `boink_engine_env(block) -> RocList(u64)` | `Host.model!`, `Host.env!` (read only; safe from `boink_host_on_free`) |
| `boink_engine_live(handle) -> bool`, `boink_engine_epoch() -> u32` | stale replies; `when!` wakeups (R10) |
| `boink_engine_ops(*len) -> *const Op`, `boink_engine_ops_clear()` | the op buffer |
| `boink_engine_render() -> RocStr`, `boink_engine_check_report(...)` | the render law check and the convention check (debug builds) |
| `boink_engine_deinit()` | free everything (0 live Roc allocations at exit) |

Rust exports: `boink_host_fatal(msg, len) -> !` (OOM, `H.fail`, Zig panics),
`boink_host_on_free(block)` (a block is about to be freed: cancel the tasks it owns, R7; keep the R9
snapshot), `boink_host_log(ptr, len)`.

About 16 + 3 functions. Size estimates [inferred, from the web `Web` adapter (~250 lines of `H`),
the DVUI `engine/engine.zig` (505 lines) and `ops.zig` (61)]: **Zig native adapter 500–700 lines**,
**Rust side of the boundary 300–400 lines** (FFI declarations, safe wrappers, the op reader), plus the
op applier (2.4) and event router (2.5), which are new code in any design.

### 2.4 Engine → DOM: an op buffer, applied by Rust

The adapter uses **`.html` output, as the web does**, and writes an op buffer like `ops.zig`:

- TEMPLATE(ti, html, refs), CLONE(ti, base, before), TEXT(h, value), ATTR(h, name, value),
  PROP(h, name, value), BOOL(h, name, flag), ON(h, event, block, handler), MOVE(first, last, before),
  REMOVE(first, last), SUB(block, sub, kind, arg), UNSUB(block, sub).
- Native records instead of wasm32 words: `extern struct Op { code, a, b, c, d, s1_off, s1_len,
  s2_off, s2_len: u32 }` (36 bytes), plus one byte arena. **Every string (names, values, the
  template HTML, the TEMPLATE refs as u32 words) is copied into the arena and given as offset and
  length** [M0: `platforms/blitz/engine/ops.zig`]. Pointers into engine memory were the first plan,
  but a native small `RocStr` keeps its bytes inline in the struct, so a name's address depends on
  where the template keeps it; offsets also stay valid when the arena grows. Rust reads
  `boink_engine_ops` and `boink_engine_arena`, applies, then calls `boink_engine_ops_clear`.

Why `.html` and not the DVUI's `.tree` output: the DOM a template makes is then **the same as the
web host's** (adjacent static texts joined, void tags without children, one `style` group per
element), so the web and the desktop share the render law and the e2e expectations. No host reads
the template HTML with an HTML parser (XS1d): a parser's tree construction moves nodes (foster
parenting of text in a `table`, implied end tags of `p` in `p`, the adoption agency of `a` in
`a`, RCDATA in `title`), and the engine's ref paths then name other nodes. The web builds it with
DOM calls (`runtime.js` `build`), and the Blitz host with its one reader of the engine's grammar
(`host/src/fragment.rs`, total: every input ends, nothing panics), whose two sinks are the Blitz
document (`create_element`, `create_text_node`, `create_comment_node`, `append_children`) and
opdom; the reader makes exactly the nodes the engine printed. `DocumentMutator` has the operations
the applier needs [measured in the spike]: `deep_clone_node`, `set_node_text`, `set_attribute`,
`insert_nodes_before`, `remove_node`; refs are paths (the scheme Dioxus uses), walked with a
check (`fragment::resolve`: a ref that names no node is a fatal error with the template id). The
template's HTML is built once per document and namespace into detached top-level nodes, the
prototype each CLONE copies.

Why a buffer and not per-op `extern "C"` callbacks:

1. **Fibers.** Task writes refresh on the main stack already, but the write *compute* runs on a
   fiber; a buffer guarantees that no Blitz or Stylo code ever runs on a fiber stack (rule 4 of
   STACK-OPTIONS 8.2), whatever the engine does.
2. **Borrowing.** Rust never holds a `blitz-dom` borrow across a call into Zig: the applier runs
   after the engine has returned. There is no callback that needs `&mut BaseDocument` from a
   global while another borrow is live.
3. **Batching.** One `doc.mutate()` per turn per document; `DocumentMutator::flush` processes
   `<style>` elements and form owners once.
4. **Same shape as the web** (`ops.zig` → `runtime.js` `apply`), so the applier is a port of
   `runtime.js`'s `apply` (TEMPLATE, CLONE, …), with the same handle table semantics.

The applier keeps `handle -> (window, NodeId)`. The root (the main window's `<body>`) has no handle:
it is `before = NONE` ("the end of the root"); node handles start at 1 [M0].

### 2.5 Events: Blitz → engine → Roc → ops

```
winit event -> UiEvent -> EventDriver::new(&mut doc, Router).handle_ui_event(..)   [doc borrowed]
                 Router::handle_event(chain, event, ..): for node in chain, look up ON entries
                 (node, event name) -> push (block, handler, data) to PENDING; return
          <- driver dropped, doc borrow released
for (block, handler, data) in PENDING: boink_engine_dispatch(..)                       [no doc borrow]
apply op buffer to documents                                                           [doc borrowed]
```

- `data` is built exactly as `runtime.js` `onEvent` builds it: the key name for key events,
  `"true"`/`"false"` for checkbox and radio, the field value, the first text field for `submit`, the
  file descriptor for file inputs; subscriptions use `keyData` (`key\tcode\tflags`).
- Bubbling follows `runtime.js`: walk `chain` from the target up to the root; a non-bubbling event
  is for its target only.
- `preventDefault` is decided by the host from static data (the `key` subscription's `prevent` flag,
  `submit` always), so no Roc call happens inside the driver.
- Dispatch is deferred to after the driver, so Roc handlers run with no Blitz borrow, on the main
  stack. A handler's writes refresh before any task it started runs (R4) because tasks run later in
  the turn.

**Re-entrancy.** The engine is not reentrant. Paths that could re-enter it:

| Path | Rule |
|---|---|
| A handler (inside `boink_engine_dispatch`) calls a hosted function | `roc_start`, `roc_cancel_key`, `roc_call` non-waiting kinds only enqueue or answer; none calls a mutating engine entry. `roc_write` from the main stack while the engine runs acts is queued and committed after `runActs` returns (assert in debug) |
| `boink_host_on_free` during a refresh | may call only read entries (`boink_engine_env`, `boink_engine_model`) |
| A fiber calls `roc_write` | compute on the fiber, commit via `callOnMain` (the fiber switches to the main stack, which is not inside the engine: fibers only run from the scheduler's turn) |
| A native dialog pumping the loop | dialogs run on IO threads (6.4), never on the main thread |

The adapter keeps a Zig-side `in_engine` flag and calls `boink_host_fatal` on a violation.

### 2.6 Memory, panics, errors across the boundary

- **One allocator family.** Roc memory: Rust's `roc_alloc` on glibc `malloc` (as DVUI's `roc.zig`).
  Engine memory: Zig `std.heap.c_allocator` (also `malloc`). Rust: the system allocator. Ownership
  never crosses implicitly: Roc values follow the glue's ownership rules (hosted arguments owned by
  the callee, provided results owned by the caller); engine buffers are read by Rust only between an
  engine call and `boink_engine_ops_clear`; Rust copies what it keeps.
- **Panics.** Rust: `panic = "abort"` in every profile, a panic hook that logs the running task's
  path. Zig: `pub const panic = std.debug.FullPanic(fatal)` routes bounds and safety panics to
  `boink_host_fatal` [measured in `zlink/`]; `H.oom` and `H.fail` call it too. No unwinding ever
  crosses Zig, Roc or a fiber switch.
- **Engine build mode.** `ReleaseSafe` for the engine (bounds checks are cheap next to Roc calls);
  the debug convention checks stay a runtime flag as today.
- **Roc crashes** keep R14: `roc_crashed` on a fiber abandons the task; on the main stack (a hole, a
  handler, a defer, a commit) it is fatal.

### 2.7 Build and linking

**Recommendation: `build.rs` runs the pinned `tools/zig/zig`** to build `libboink_engine.a` for the
Cargo target, from the repo's `hostlib/engine` and `platforms/blitz/engine/`. Reasons: the engine
changes together with the web host and the core package; a checked-in binary would drift and need a
second CI path. `zlink/build.rs` (40 lines) is the prototype [measured]:

```
zig build-lib -static -fPIC -fcompiler-rt -lc -OReleaseSafe -target <zig triple> -femit-bin=$OUT_DIR/libboink_engine.a
cargo:rustc-link-lib=static=boink_engine
```

- **compiler-rt:** `-fno-compiler-rt` fails to link (`__zig_probe_stack` is Zig-only); with
  `-fcompiler-rt` Zig's compiler-rt symbols are weak and do not clash with Rust's `compiler_builtins`
  [measured]. **Checked in M0** (`scripts/blitz-crt.py`, part of `scripts/blitz.sh test`): a
  host-linked `roc build` adds the Roc builtins object (embedded in `roc`, carved out of it for the
  check) to the app object; its compiler-rt routines are all weak (1374 over the 7 embedded x86-64
  builds), Zig's are weak (229), and Rust's `compiler_builtins` has 28 strong ones (`__absv*`,
  `__addv*`, `__subv*`, `__mulv*`, `__neg*`, `__cmp*`/`__ucmp*`, `__parity*`, `__popcount*`,
  `__ffsti2`) and 130 weak. No global symbol is strong in two producers, so Rust's strong ones win
  and nothing clashes [measured]. The app objects define only `roc_*` symbols. A future Roc that
  makes a builtin routine strong would clash with Rust's strong copy: the check fails then.
- **LTO:** Rust LTO applies to Rust only; the Zig objects are native code. No cross-language LTO
  (Zig 0.17's LLVM and rustc 1.100's LLVM differ); the boundary is coarse (one call per event or
  turn), so nothing is lost.
- **Prebuilt host for app authors.** The Rust crate builds as a `staticlib`; the Zig archive is
  bundled into it (`static` link kind bundles). The release ships `targets/<target>/libhost.a` per
  target, and `main.roc` lists `inputs: ["Scrt1.o", "crti.o", "libhost.a", app, "crtn.o", "libc.so"]`,
  `output: Exe` [M0; the compiler rejects `Executable`]. `roc build` links a glibc executable from
  these inputs only (no `-lc`, no start files of its own; basic-cli has no glibc target, only musl
  with `crt1.o`, `libunwind.a`, `libc.a`). M0 copies the start files from the build machine and
  writes `libc.so` as a GNU ld script naming `libc.so.6`, `libc_nonshared.a`, `libm.so.6` and
  `libgcc_s.so.1` (Rust's std needs the unwinder symbols even with `panic = "abort"`). A release
  (M6) must ship its own: Zig's glibc stubs and start files are the hermetic route, but Zig makes
  `crt1.o` (not PIE) while roc links with `-pie`, so it needs `Scrt1.o` built too.
  App authors need neither Zig nor Rust. Final binaries need only libc, libm, libgcc_s at run time
  [measured: `ldd`]; Wayland, X11, xkbcommon, Vulkan/GL and fontconfig are `dlopen`ed.
- **Targets.** Zig maps the Cargo triple (`x86_64-linux-gnu`, `aarch64-linux-gnu`, `aarch64-macos`,
  `x86_64-macos`, `x86_64-windows-gnu`/`-msvc`). Zig cross-compiles the engine anywhere; Rust needs
  each target's std and a linker, and macOS needs an SDK. **Build each OS's host on its own CI runner**
  (Linux x64/arm64, macOS arm64 with x64 via `--target`, Windows x64 MSVC) rather than cross-building
  Rust from Linux. Windows: build the engine with `-target x86_64-windows-msvc` to match the Rust
  MSVC target's CRT.
- **Developers** of the platform need Rust (stable, pinned with `rust-toolchain.toml`) and the
  repo's `tools/zig/zig`. One command: `cargo build -p roc-boink-blitz-host` (build.rs finds Zig through
  `BOINK_ZIG` or the repo path).

### 2.8 Tests of the engine

The engine tests stay in Zig (`compile_html_test.zig`, `compile_tree_test.zig`, `keyed.zig`,
`lis.zig`, run by `zig build test`). The native adapter gets Zig unit tests of its op encoding. The
desktop host's Rust tests drive the engine through the C surface with real compiled Roc test apps
(9.2). The web and desktop share one engine, so there is nothing to keep in sync.

### 2.9 When a Rust port would be justified

No evidence found that it is needed. A port becomes the better choice only if one of these shows up
during M0–M2: the Roc app object and two compiler-rt copies cannot be reconciled on some target;
`build.rs` + Zig cannot produce a library for a target we ship (e.g. Windows MSVC CRT mismatches);
or the adapter needs fine-grained synchronous DOM queries from inside the engine (it does not
today: the engine never reads the DOM). Cost of a port if it comes to that [inferred]: ~2.4k Zig
lines → ~2.5–3k Rust, plus porting `compile_*_test.zig` as conformance fixtures.

---

## 3. Blitz: what we use, what we patch

### 3.1 Crates

`blitz-dom` (features `accessibility`, `system-fonts`, `svg`, `woff`; not `file-input` unless we
route it, 7.3), `blitz-html` (template and `<style>` parsing), `blitz-paint`, `blitz-traits`,
`anyrender`, `anyrender_vello` (GPU), `anyrender_vello_cpu` (tests), `accesskit_xplat` (the adapter
Blitz uses without `blitz-shell`), `fontique` with `fontconfig-dlopen` [measured: needed to build
without pkg-config]. Not used: `blitz-shell` (we own the loop), `blitz-net` (reqwest + tokio; we
serve embedded assets), `blitz` (the umbrella), Dioxus crates.

### 3.2 Our implementations of Blitz traits

| Trait | Our implementation |
|---|---|
| `ShellProvider` | per window: `request_redraw`, `set_cursor`, `set_window_title`, `set_ime_enabled` / `set_ime_cursor_area` → `Window::request_ime_update`, clipboard (6.4), `open_file_dialog` (7.3) |
| `NetProvider` | `asset:` URLs and relative URLs served from the app's embedded assets, synchronously; anything else refused (no file system, no network from CSS) [decided: embedded only]. **M4:** remote `http(s)` URLs of `<img>`, CSS `url()` and `<link>` are never downloaded at run time either [decided]; each refusal is reported once on standard error with the URL and how to embed it (6.5) |
| `NavigationProvider` | `links.rs` (DF5): a click on an `<a href>` (Enter on a focused one is a click: LK1, patch 0055) hands an http, https or mailto URL (the parsed scheme) to the OS opener, in a window only; any other scheme, a URL inside the app and an `href` the URL parser refuses (LK2, patch 0069: `unparsable_link`) are refused with one log line. Form navigation is ignored (submit comes as an event, 3.3) |
| `Ctx.port_send!` (not a provider) | Nothing to act on: `main.roc` `say!` gives its kind to the host (`Host.call!` kind 58), and `ignored.rs` (NV1) writes one line at the first call |
| `EventHandler` | the router of 2.5 |

### 3.3 Patches to carry (each a small upstream PR) and gaps found

| Item | Status [source: Blitz `main` 6636442] | Plan |
|---|---|---|
| `submit` DOM event | **missing**: `DomEventData` has no `Submit`; implicit submission goes straight to `NavigationProvider::navigate_to` | **M3: patch 0001** (a cancelable `submit` at the form; navigation is its default action). M2 synthesised it in the router |
| `change` event | missing | **M3: patch 0002** (checkbox/radio after `input`; text fields on blur and Enter when the value changed). M2 derived it in the router |
| `placeholder` painting | not painted | **M3: patch 0004** |
| `accent-color` | ignored (checkbox painted with `color`) | Q4 (2026-11-23): Stylo patch 0001 (enabled for Servo) and Blitz 0033 (checkboxes and radios paint with it) |
| Hit test ignores overflow clips | a point above a scrolled list hits its hidden rows [measured, M3] | **M3: patch 0008** |
| `getBoundingClientRect` of a scrolled box | moved by its own scroll offset [measured, M3] | **M3: patch 0006** |
| `disabled=""` still focusable | `disabled` parsed as a bool [measured, M3] | **M3: patch 0007** |
| Clicks on disabled controls | dispatched (only the default action is skipped) [measured, M3] | patch 0022 (Q2): no click on a disabled control or inside one; the router's workaround is gone |
| `<select>` | not in `main` (a PR was opened 2026-10-28) | DF1: Blitz patch 0065 (selectedness, the box, the keys, the accessible combo box) and the host's list (`platforms/blitz/host/src/select.rs`, 8.3); see 12, "DF1". `packages/ui`'s `Select` stays for an app that wants its own look |
| IME | preedit, commit, delete-surrounding, cursor area, preedit underline: **present** | M2: headless test (`tests/blitz/m2/ime.scm`) and the manual check `tests/blitz/manual/ime.sh` (fcitx5/ibus) |
| blitz-shell's IME enable | `set_ime_enabled` enables with **no** capabilities, so winit (Wayland `text_input`) discards every later cursor-area update ("without capability enabled") | our shell enables with the cursor-area capability and an initial area; **M3: patch 0005** for blitz-shell (not used by our host) |
| Focus on click | a button takes the focus in the **click's** default action (browsers: on mousedown), so a submit button's `submit` comes before the field's `blur` | **M3: patch 0003** (focus on pointerdown) |
| No-change `resolve` is O(n) | 14–17 ms at 10k rows [measured] | host only resolves after changes; **perf pass: patches 0016–0018** (construction and rounding skip unchanged subtrees; a no-change resolve is O(1), a change costs its path's siblings, 12 Perf pass) |
| blitz-shell's winit→Blitz converters are `pub(crate)` | ~300 lines | copy into our host; PR to make them public |
| `open_file_dialog` is synchronous | blocks the main thread | we do not use it for `File.choose!` (6.4) |

Pinning: a git rev of Blitz `main` in `Cargo.toml`, our patches as a branch on a fork used only as
the `[patch]` source until each PR merges; rebase on upstream monthly (Stylo breaks monthly).
**M3 deviation:** no fork; the patches are files in `platforms/blitz/patches/blitz/` (with a
note per patch in its `README.md`), applied by `scripts/blitz.sh sources` to a checkout of the
pinned rev in `.tmp/blitz/blitz-src`, which the host's `[patch]` section points at.

---

## 4. Fibers in Rust

**corosensei** (Wasmtime's coroutine crate: x86_64, AArch64, RISC-V, Windows fibers handled) for the
switch; the scheduler is a port of `sched.zig` + `tasks.zig` + `guard.zig` (4.9k Zig lines) to Rust.

- One `Coroutine<(), Wake, ()>` per task, `DefaultStack` of 256 KiB with a guard page, pooled (as
  `fiber.zig`'s `Pool`). A Roc call in a hosted function suspends with `yielder.suspend(..)` in the
  middle of Roc frames; the spike suspended a fiber inside Zig frames that called back into Rust
  [measured].
- **Abandon** (R14 crash, guard hit, watchdog R15): the main stack calls `force_reset()` and drops
  the coroutine; no destructors run on the dead stack, which is what Roc needs (its heap leaks, as
  today) [measured: `force_reset` then drop, with `panic = "abort"`].
- **Stack overflow** in a task: corosensei's trap support lets a `SIGSEGV` handler on the guard page
  switch back to the parent [measured in M1: a guard hit in Roc code abandons only that task; see
  12, M1].
- **Safety rules** (STACK-OPTIONS 8.2): `panic = "abort"`; fibers always return to the turn that
  resumed them; no reentrancy into the engine or the scheduler (guard flags, as `guard.zig`); no
  Blitz, winit, wgpu or AccessKit call from a fiber stack (only Roc, our scheduler, and the engine's
  `write_compute`). `callOnMain` runs engine commits and anything else that must not run on a fiber.
- The **thread-local current-task** pointer stands in for `sched.current`; hosted functions find
  their task through it, as today.
- `Host.spawn!`/`take!`/`first!`/`join!`, scopes, defers, keys, `when!`, the 8 ms budget and the
  watchdog keep DESIGN.md R1–R18 exactly. The port is checked by the existing scheduler suites
  (`tests/dvui/sched` 27 files, `fiberpf`, `scripted`), which are Roc apps with expected traces.

The scheduler stays in Rust, not in the Zig library, because it is desktop-only (the web runs tasks
with JSPI), its waits end in Rust IO, and `fiber.zig` is x86_64-Linux-only. Keeping it in Zig would
save the port but leave the hottest concurrency path split across two languages.

---

## 5. Event loop and windowing

### 5.1 winit, not SDL3

- Blitz's events, IME types and the `ShellProvider` calls are modelled on winit; blitz-shell's
  converters are ~300 lines we copy. With SDL3 we would write all of them plus a wgpu surface from
  SDL's window handle and lose sctk-adwaita.
- winit 0.31 gives `EventLoopProxy::wake_up()` (thread-safe, coalescing) → `proxy_wake_up`, and
  `ControlFlow::WaitUntil(deadline)` for timers [source: winit docs; used by blitz-shell].
- Wayland decorations: winit's default feature `wayland-csd-adwaita` draws CSD via sctk-adwaita
  when the compositor has no xdg-decoration (GNOME) [source: winit-wayland features]. Use
  `wayland-csd-adwaita-skrifa` to reuse skrifa. This replaces `decor.zig`.
- Risk: winit 0.31 is a beta pinned exactly by Blitz (`=0.31.0-beta.4`). We follow Blitz's pin.

### 5.2 The loop

We use `EventLoop::run_app` with our `ApplicationHandler` (not `pump_app_events`): it is the
portable path, and the scheduler runs inside callbacks under the 8.2 rules.

| Callback | Work |
|---|---|
| `window_event` | convert, run the `EventDriver` with the router (records only), handle resize/scale/close/IME/focus; `request_redraw` if Blitz state changed (hover, caret) |
| `proxy_wake_up` | nothing but note "completions pending" |
| `about_to_wait` | the turn: completions → timers → dispatch recorded events → fibers (8 ms budget, repeat while runnable up to 16 ms) → apply ops → subscriptions (`task` starts) → `resolve` changed documents → `request_redraw` → choose `ControlFlow` (`Poll` if fibers remain runnable, `WaitUntil` next timer / caret blink / animation, else `Wait`) |
| `RedrawRequested` | `paint_scene` + present for that window; no Roc |

Never call Roc from `RedrawRequested`, `can_create_surfaces` or `destroy_surfaces`. On macOS and
Windows, live resize and menu tracking run nested loops that keep calling our handler; the turn is
an ordinary function call there (fibers always return to the turn), so it stays correct.

### 5.3 Multiple windows

A window is an element of the view: `<boink-window title=… width=… height=…>` made by the new `Window`
module (7.1). Each OS window has its own `BaseDocument` (Blitz node ids are per document).
`Window.window(attrs, content)` wraps `content` in a slot (`Html.show(always_true, content)`), so a
`boink-window` element's only child in its template is the slot anchor; the applier creates the
window and its document when it clones a `boink-window`, and moves the anchor (a comment node) into
the new document's `<body>`. Every block cloned before that anchor lands in that document. Content
written directly in a `boink-window` element moves there too, as a copy of its nodes. Content
outside any `boink-window` goes to the main window (the first `boink-window`, else a default window).
`close` on a `boink-window` dispatches its `on_close` handler; with none, closing the main window
exits (R17). On the web, `boink-window` is an unknown element rendered in place.
**Built in M6 (12, M6):** as above, with one handle table `(window, NodeId)` for all documents;
unmounting a window closes it, unmounting the main window's `boink-window` ends the app; a
secondary window without `on_close` stays open; the window attributes (title, size, limits,
position, resizable) are live; `Window.close!`/`set_title!` were not needed (attributes and
unmounting do it).

**No usable GPU (GP1, `host/src/gpu.rs`).** A window whose renderer cannot be made (no surface,
adapter, device, configured surface or vello renderer: `ResumeError`, `patches/anyrender/0003`)
ends the app: one line on standard error, no turn runs any more, the normal shutdown, exit 1. A
later window is as the first: it would stay blank. The line and its wording are in
docs/RECIPES.md, "No usable GPU". `scripts/blitz.sh gpu` (in `window`; `tests/blitz/gpu`)
forces each case in a real window, with no Vulkan driver and with a Vulkan layer that makes one
call fail; the host has no test hook for it.

### 5.4 Idle and IME

Idle: no turn and no frame without input, a timer or a completion [measured: 0–10 ms CPU over 3 s,
1–2 frames]. IME: section 6 of `blitz-spike.md`: winit `Ime` → `UiEvent::Ime`, Blitz edits the focused
input; Blitz calls our `ShellProvider` to enable IME and place the candidate window.

---

## 6. IO

### 6.1 Threads and the completion queue

- A small pool of IO threads (default 4) for blocking work: HTTP requests, file operations,
  process waits, dialogs. Each WebSocket gets its own reader thread plus a writer channel.
- Completions go into one MPSC queue (`std::sync::mpsc` or `crossbeam-channel`), then
  `proxy.wake_up()`. The main thread drains them in FIFO order (R5) and copies bytes into Roc `Str`
  and `List` there. IO threads never touch Roc memory.
- Cancellation: each in-flight job has an `Arc<AtomicBool>` plus, for sockets, a shutdown of the
  underlying `TcpStream` from the main thread.
- **No tokio.** ureq and tungstenite are blocking and need no runtime; accesskit_unix uses its own
  `async-io` thread. tokio would only be justified for thousands of concurrent sockets.

### 6.2 HTTP(S)

`ureq` 3 with `rustls` (provider `ring`: builds with `cc`, no cmake or nasm) and root certificates
from `rustls-native-certs` with `webpki-roots` as the fallback. Timeouts map to status 1 as today.
This replaces `http.zig` and `tls-records`.

### 6.3 WebSockets

`tungstenite` 0.30 over a `rustls` stream (`rustls::StreamOwned`), one thread per connection doing
blocking reads with a read timeout so it can see shutdown and send pings; writes go through a
channel the thread services between reads (or a cloned socket for the writer). The `Host.ws!` kinds
and statuses stay the DVUI ones (DESIGN.md 5.3), so `WebSocket.roc` and roc-websocket's feature
records work unchanged. This replaces `ws.zig` and `transport.zig`.

### 6.4 Files, processes, stdio, clipboard, dialogs

- Files and processes: `std::fs`, `std::process` on IO threads; `File.watch` on `notify` (inotify).
- stdio: a writer thread keeps R16 ordering; stdin reader thread as today.
- Clipboard: winit 0.31's data-transfer API (the `parley_code_editor` example in Blitz uses
  `event_loop.set_clipboard` and `fetch_data_transfer`) [source], else `arboard`.
- File dialogs: `rfd`'s `AsyncFileDialog` (xdg-desktop-portal on Linux) driven to completion on an
  IO thread with `pollster`; the result is a completion. Never a modal call on the main thread.

**As built (M4, see 12 M4):** a pool of up to 64 worker threads started on demand (not 4: each
HTTP request blocks one), the existing completion queue (`completion.rs`, a mutex and a
condition variable plus the waker), a `Cancel` handle per operation (a flag and a hook that shuts a
socket down or kills a process group); a file watch on raw inotify with a polling fallback, not
`notify`; the clipboard on `arboard`, not winit's data transfer; rfd's blocking `FileDialog` on a
thread of its own.

### 6.5 Images and the network [decided, M4]

The platform never downloads a remote URL for `<img>`, CSS `url()` or `<link>` at run time. The
asset provider (`shell::AssetNet`) serves `asset:NAME` (and relative URLs) from the app's embedded
assets and refuses everything else; a refusal is reported once per URL on standard error, naming
the URL and pointing to `Desktop.add_assets!` (`BOINK_QUIET_ASSETS=1` silences it; the harness reads
the list with `expect refused URL`). Reasons: no tracking or network traffic the app did not ask
for, the same rendering offline, deterministic tests.

- **Images from data** need no new API: a task that got image bytes at run time (its own
  `Http.send!`, a file) calls `Desktop.add_assets!` with them (call kind 48 works from a task)
  and then writes the `src` as `asset:NAME`; the attribute change makes Blitz load it
  (`tests/blitz/m4/images`). A small `Image.from_bytes` helper in `packages/html` (like DVUI's
  `Asset`) would remove the hand-written `name`/`bytes` type; not needed for M4.
- **A possible future option, not built:** downloads at build time. A build step like
  `scripts/tailwind.sh` reads a list of pinned URLs, each with a SHA-256, fetches the ones whose
  hash does not match the cached file, checks the hash and writes them where the app's
  `import "..." as x : List(U8)` finds them, so they are embedded and registered as assets like
  any other file. The web platform could use the same list to copy the files next to the page.

---

## 7. The platform API

### 7.1 Modules

| Module | Source | Notes |
|---|---|---|
| `Host` (private) | DVUI `Host.roc` | the same hosted set: `call!`, `write!`, `model!`, `env!`, `start!`, `cancel_key!`, `spawn!`, `join!`, `take!`, `first!`, `scope_open!`, `scope_close!`, `ws!` |
| `Task` | web/DVUI `Task.roc` | same API as the web (`spawn!`, `await!`, `scope!`, `all!`, `race!`, `timeout!`) |
| `WebSocket` | DVUI `WebSocket.roc` | roc-websocket's feature records, same as the web |
| `Args`, `Clipboard`, `Desktop`, `File`, `Process`, `Timer` | DVUI modules | kinds unchanged; `Desktop.add_assets!` stays and feeds the `NetProvider` |
| `Window` (new) | – | `window : List(Attr(s)), View(s) -> View(s)` (`title`, `width`, `height`, `resizable`, `on_close`), `close!`, `set_title!` via call kinds |

`main.roc` is the DVUI platform's header (same `requires`, `provides`, `hosted`) with
`view_for_host = Template.lower_checked(view, ctx_for)` and `Html` views. Targets:
`x64glibc: { inputs: ["Scrt1.o", "crti.o", "libhost.a", app, "crtn.o", "libc.so"], output: Exe }` (2.7),
then arm64, macOS, Windows.

### 7.2 One view, two platforms

Views are written against `packages/html` and `packages/core` only. A shared `App.roc` holds
`Model`, `init!`, `view`; `web.roc` and `blitz.roc` are three-line app headers naming the
platform. Platform-specific effects go through `Ctx`/`Io` (HTTP, timers, tasks work on both);
desktop-only calls (`File`, `Process`) are used from tasks in the desktop app file or behind an
app-level record of functions. `Window.window` renders in place on the web.

### 7.3 CSS, Tailwind, assets

- Stylesheets are `<style>` elements in the view (`Html.el("style", [], [Html.text(css)])`) with
  `import "tw.css" as tw : Str`: identical on web and desktop, and Stylo handles them [measured:
  Tailwind v4 output renders]. Tailwind runs with the pinned CLI over the `.roc` sources as today.
- Images and fonts: `Desktop.add_assets!` (embedded bytes) and `asset:name` URLs in `src`/`url()`;
  `@font-face` with `asset:` URLs. On the web the same names resolve to files next to the page.
- Default font: bundle one UI font (e.g. Inter or Noto Sans, OFL) and set it in the host's UA
  sheet, with system fonts as fallback (CJK, emoji). Tests run with system fonts off (9.1).
  **M3:** Noto Sans Regular and Bold, Latin subsets (24 KB each, `host/fonts/`, OFL); the
  harness uses them only, the window adds them to the system fonts (`BOINK_FONTS=bundled`: only them).
- Tailwind role colours under a theme class: `packages/html/boink.css` (M3), the role
  utilities with `@theme inline`, so `bg-surface` reads `var(--boink-surface)` where it is used and
  `.dark { --boink-*: ... }` anywhere in the tree switches them (web and desktop alike).

---

## 8. HTML frontend on Blitz: coverage and gaps

### 8.1 Events

Present in Blitz [source: `DomEventData`]: pointer*, mouse*, touch*, `click`, `dblclick`,
`contextmenu`, `wheel`, `scroll`, `keydown`/`keyup`/`keypress`, `input`, IME (`composition`),
`focus`/`blur`/`focusin`/`focusout`. Missing: `submit`, `change` (3.3). Window-level sources
(`Html.on_window`, the `key` subscription, `every`) are host subscriptions, as in `runtime.js`
`startSub`.

### 8.2 Controls, focus, scrolling

`input` (text, password, checkbox, radio, file, range), `textarea`, `button`, `label`, `details`, forms;
focus with Tab (`focus_next_node`); `overflow: auto/scroll` scrolling with wheel, drag and the
keys (arrows, Page Up and Down, Space, Home and End: KB4, Blitz patch 0061); the element that Tab
or `focus()` focuses scrolled into view, and a scrolling box with no focusable element in it a
Tab stop (KB4); overlay scrollbars behind `blitz-paint/scrollbars`. Props (`Html.prop_of("value")`, `checked`) map to
`set_attribute` plus the text-input value update Blitz does for `value` [source: `mutator.rs`, "Update text input value"];
the `value` of a `textarea` with no editor yet makes its editor (`blitzview.rs` `textarea_editor`), as
Blitz would make it from the element's text. A file input is a button "Choose file" and the chosen
file's name or the number of files, as generated content of the host's UA sheet
(`platforms/blitz/host/src/fileinput.rs`); to AT-SPI a push button described by that text (`a11y.rs`).
Enter and Space on a focused one are a click (KB1, Blitz patch 0055), and the router opens the chooser at
an uncancelled click (`router.rs` `FILE_CLICKS`). Enter and Space on a details' first summary are a click too,
which toggles its `open`; the render law leaves that `open` out (`opdom.rs` `law_attr`, both canons).
Tab stops once per radio button group, at its checked radio button or else its first one, and the arrow
keys move through the group and check the radio button they reach (KB8, Blitz patch 0062); the first
element with `autofocus` takes the focus when it is inserted (KB10: blitz-dom's feature `autofocus`, with
HTML's candidates in 0062). See 12, "KB8, KB10". A range draws Chromium's track and thumb, takes the keys
(arrows, Page Up and Down, Home, End) and the pointer (a press moves the thumb there, a drag
follows), with `input` per change and `change` at the end; the user's value is kept apart from
the `value` attribute, which the engine writes (DF3, Blitz patch 0063; see 12, "DF3"). A `select`
shows its selected option's label and an arrow, takes Chromium's keys (arrows, Page Up and Down,
Home, End, typeahead) and opens its list on a press, Space, Enter, Alt+arrow and F4; its selected
option is read from the `value` attribute (the engine's write) and the user's choice, kept apart
(DF1, Blitz patch 0065; see 12, "DF1").

### 8.3 Components we write (Roc + CSS, in a `packages/html` companion `packages/ui`)

**M5 wrote select, menu, dialog, slider, colour picker, tree and table (12, M5).**

Menu and context menu (absolutely positioned layer, keyboard navigation, outside-click closes),
dialog/modal (fixed overlay, focus trap; the web's `show_modal` maps to it on desktop), select and
combobox (until Blitz's `<select>` lands), tooltip, tabs, table with sticky header, tree view,
colour picker (gradients + pointer events), toast. They work on the web too. Popups beyond the
window's bounds (OS-level popup windows) are out of scope for v1.

Popups in the window (DF1). The list of a `<select>` is the host's, not Blitz's: Blitz asks for
it (`ShellProvider::open_select`, with the select's rect, rows and selected row, as it asks for a
file dialog), and the host draws it as its own element after `<body>` (`#boink-select-list`,
role `listbox`, a row of role `option` per option and group label), on Blitz's top layer
(`show_popover`, 0065 on 0064's top layer), so it is painted and hit-tested over the page and
over a modal dialog, and the page under it is not inert. It is placed below the box, or above it
when there is less room below and more above, clamped to the window's height, at least as wide
as the box and moved left to end in the window (`select::place`); it cannot go past the window.
The render law reads `<body>` only, so the list is not part of the canon. The host takes the keys
and the pointer while it is open (`select::intercept`, before Blitz): the arrows, Page Up and
Down (a page of rows), Home, End and typeahead move the highlight; Enter, Tab and a click on a
row choose; Escape, Alt+arrow, a press or a wheel outside, a resize, the window losing the focus
and the focus leaving the select close it (choosing the row the keys moved to, as Chromium); a
press outside also reaches the page. The list follows its select at the end of each pass
(`select::refresh`): it closes when the select is gone or disabled, and its rows follow a change
of the options.

### 8.4 Large lists: culling in the engine

**Done in M5, with the window in the model instead of the engine (12, M5).**

`resolve` costs ~14–17 ms for 10k rows **even with no change** and ~0.3 ms for 1k [measured], so:

1. The host resolves a document only when ops were applied, input changed Blitz state, or an
   animation runs.
2. **Spacer-based culling in the engine**, shared with the web: a new `each` variant
   (`Html.each_window(lens, key, row_px, view)`) mounts only the items in the visible window plus an
   overscan, with a top and a bottom spacer element sized `start * row_px` and
   `(len - end) * row_px`. The host reports the scroll container's offset and height with a
   subscription (`scroll` events are in Blitz), the engine moves the window, reusing blocks by key.
   Fixed row height first; measured heights later. Target: 100k items with a resolve under 2 ms.
3. **Perf pass (12):** Blitz's construction and rounding skip unchanged subtrees (patches
   0016–0018): a resolve with no change is O(1), and one after a change costs the elements on its
   path and their siblings (about 2 ms among 10,000 siblings, 0.16 ms for a wheel step of an
   unculled 10,000-row list, was 17 ms). Culling still bounds the mount and the per-sibling passes.

---

## 9. Testing

### 9.1 Headless host tests (Rust, `cargo test`, no display)

- A test harness like Blitz's `blitz-test-harness`: build the host's documents with no window,
  drive the real engine and a compiled Roc test app, `resolve`, read rects with
  `get_client_bounding_rect` [measured in the spike], paint with `anyrender_vello_cpu` to RGBA.
- **Rect goldens**: per element `tag#handle [x,y w×h]` (the spike's `todos-rects.txt` format).
  Deterministic: system fonts off, the bundled font only, scale 1, fixed viewport.
- **Pixel goldens**: PNG compare with a small per-channel tolerance; few of them (paint regressions),
  rects carry most checks.
- **Scripted input**: the script vocabulary of `loop.zig`/`script.zig` (`click SEL`, `type SEL
  "text"`, `key ctrl+a`, `toggle`, `submit`, `focus`, `expect text|attr|checked|count|texts|law`,
  `until`, `wait`, `idle MS MAX_CPU`, `screenshot`), with selectors resolved by Blitz's
  `query_selector`, events synthesized as `UiEvent`s (the spike's click/type/IME), and every step
  bounded (step and time limits).
- **Render law** every turn in check mode: serialize the document's body and compare with
  `roc_render` (the web's law check).
- **Scheduler suites**: `tests/dvui/sched`, `fiberpf`, `scripted` ported to the Rust host's
  simulation mode (virtual clock, seeded ordering), same expected outputs.

### 9.2 Window tests (display)

- `tests/blitz/window`: the scripted driver in a real window (Xvfb or a headless Weston/Mutter),
  first-frame and idle checks (`idle 3000 60`).
- **Accessibility**: `tests/dvui/a11y/atspi.py` reused against the real window over AT-SPI (needs a
  session bus and `at-spi2-registryd`), checking roles and names from Blitz's AccessKit tree.
  **M6:** `tests/blitz/a11y` (its helpers imported from `atspi.py`), in a private D-Bus session.
- **X11 and Wayland** (WL1): the window steps run on Xvfb and on weston's headless backend
  (`scripts/hidden-display.sh`, `--wayland`), each in a sandbox with no other display. The host's
  `opened` line names each window's windowing system, and a step fails on a window that is not
  on its own.
- **IME**: manual check list (fcitx5, ibus) per release.

### 9.3 Porting the existing intents

The e2e tests (`tests/e2e/*_test.roc`, Playwright on the web) and the DVUI suites (`window` 24,
`typing` 28, `apps` 21, `goldens` 95, `real` 18, `net` 3 files) become desktop scripts where the
intent is renderer-independent (counts, texts, task behaviour, IO). DVUI rect goldens are not
reusable (different layout engine and fonts); regenerate them on the desktop and compare with
Chromium by eye once.

---

## 10. Packaging, size, startup

- Size [measured, stripped]: window binary **15.6 MB** with `opt-level = "s"` + fat LTO (24.1 MB at
  opt 3 without LTO). Expect +1–3 MB for the host's own code, AccessKit, rustls, the bundled font
  [inferred]. Use the `small` profile for releases, with `opt-level = 3` overrides for
  `vello_cpu`/`taffy`/`skrifa`/`harfrust` as Blitz's `tiny` profile does.
- Startup [measured]: first presented frame at **130–167 ms** (Wayland and X11), of which wgpu
  device+surface is ~30 ms and the window ~60–90 ms; the document itself is ready at 17 ms. Building
  the document before the window opens overlaps nothing today; M6 can try building it on a thread
  while the window and device come up.
- Run-time dependencies: libc, libm, libgcc_s only; everything else `dlopen`ed [measured]. Linux
  needs a Vulkan or GL driver (wgpu falls back to GL); document a `BOINK_RENDERER=cpu` fallback using
  `VelloCpuWindowRenderer` (softbuffer) for machines without GPU drivers.
- Build time for platform developers: ~2–3 min clean, seconds incremental [measured].

---

## 11. Milestones

Each ends with CI green (Linux first). Risky items first.

| # | Milestone | Exit criteria |
|---|---|---|
| **M0** | **Skeleton and linking.** `platforms/blitz` with `main.roc` (DVUI header, Html views), RustGlue + ZigGlue generated from it, Rust `staticlib` host with `roc_alloc` & co., `build.rs` building `libboink_engine.a` with the native adapter (op buffer only, no DOM yet), `roc build` of a counter app linking `libhost.a` | counter app builds and runs headless: `start`, a scripted dispatch, ops dumped as text; `nm` shows no duplicate strong compiler-rt symbols among Roc, Zig and Rust; 0 live Roc allocations at exit |
| **M1** | **Fibers and the scheduler port.** corosensei tasks, `Host.*` hosted functions, timers, `Task`, the simulation clock; stack-overflow trap | `tests/dvui/sched`, `fiberpf`, `scripted` pass on the Rust host with the same expected output; abandon/crash/watchdog cases pass |
| **M2** | **Blitz applier and window.** Op applier (TEMPLATE…UNSUB) on `blitz-dom`, event router, winit loop, Vello, `ShellProvider` with IME, `boink-window` main window | todos and counter examples run in a window on Wayland and X11; render law holds every turn; IME manual check with fcitx5; idle CPU check |
| **M3** | **Headless test harness.** Rect/pixel goldens, script driver, Blitz patches for `submit`/`change`/placeholder as PRs | 20+ desktop scripts from `tests/dvui/typing` and `window` intents pass headless in CI |
| **M4** | **IO.** HTTP(S) (ureq + rustls), WebSockets (tungstenite), files, processes, stdio, clipboard, dialogs | `tests/dvui/real` and `net` intents pass (local test servers); roc-websocket conformance passes |
| **M5** | **Lists and components.** `each_window` culling in the engine (web too), `packages/ui` components (menu, dialog, select, tooltip, table, tree) | 100k-row list scrolls with resolve < 2 ms; component scripts pass on desktop and in the web e2e suite |
| **M6** | **Multi-window, a11y, packaging.** (done, 12 M6) More `boink-window`s, AccessKit adapter, AT-SPI test, release bundle with prebuilt `libhost.a`, bundled font, size profile | `atspi.py` checks pass; a fresh machine runs a released app with only libc; binary size and first-frame numbers recorded |
| **M7** | **macOS, then Windows.** (portable part done on Linux, 12 M7: cross builds, per-OS fibers and IO, one GPU device; the per-OS runs wait for a machine) CI runners per OS, engine via Zig per target, fibers on AArch64/Windows | the M3 headless suite passes on each OS; the window smoke test runs on each |

---

## 12. Implementation notes

### M0 (2026-11-21)

What exists: `platforms/blitz/` (`main.roc` with the DVUI header and modules, `glue/` with
`ZigGlue.roc` and `RustGlue.roc` copied verbatim from the Roc source at `f25da45`, `engine/` with
the native adapter `engine.zig`, the op buffer `ops.zig` and the Zig glue, `host/` with the Rust
crate), `examples/blitz/counter_l3/counter.roc`, `tests/blitz/m0/` (counter and lists scripts with expected
output), `scripts/blitz.sh` (`glue [--check]`, `host`, `test`, `crt`, `bless`),
`scripts/blitz-crt.py`, and the `blitz-test` step of `scripts/ci.sh`.

- **A text DOM for headless tests.** Beyond "ops dumped as text", the host applies the op buffer to
  `host/src/opdom.rs`, a port of `runtime.js`'s `build`/`apply`/`canon`, and checks the render law
  (DOM canon = `View.render` canon) after every step, so M0 already tests the op semantics (TEMPLATE
  paths, CLONE, text holes replacing anchors, MOVE, REMOVE) that the M2 Blitz applier must match.
  It stays as the engine's renderer-free test bed. Script vocabulary: `click`, `input`, `event`,
  `expect text|attr|count|model|dom|law`, `dump dom`; selectors `tag#id.class[a=v]`, descendants in
  single quotes.
- **`RocHost`.** Rust owns a static `RocHost`; Zig keeps the pointer (`Native.roc_host` is a `var`
  in the `H` parameter, which the shared engine reads like the web's `const`).
- **Engine changes:** one, generic: `compile.zig`'s `.html` template got `deinit` (the native host
  frees everything at exit; the web never calls it).
- **Not in M0:** `boink_engine_defer_apply` (R8 defers need the scheduler, M1); hosted functions are
  stubs (`model!`/`env!` read the engine; `call!` answers status 0; `start!`/`write!` drop their box
  with a note; the task-only ones are fatal); `rust-toolchain.toml` (a pin would make rustup fetch a
  toolchain; `rust-version = "1.100"` in `Cargo.toml` instead).
- **Fiber entry.** `boink_engine_write_compute` is not a mutating entry (it only reads the model and
  the env) and refuses to run while the engine runs; `boink_engine_write_commit` is. M1 must queue a
  `roc_write` made from the main stack inside `boink_engine_dispatch` (2.5).
- **Block handles carry a generation** (e.g. `1048578` = generation 1, index 2 after a switch
  remounted a list): the router stores the handle the ON op gave, never an index.

### M1 (2026-11-21)

What exists: `platforms/blitz/sched/` (crate `boink-sched`: `fiber.rs` mmap stacks with a guard and
a pool, `guard.rs` the SIGSEGV handler, canary and `in_host` mark, `sched.rs` the port of
`sched.zig` with its 13 unit tests), the host's task layer `host/src/tasks.rs` (port of the
simulation, record and real parts of `tasks.zig`), `completion.rs` (queue + waker), `view.rs`
(DOM, task-node starts, render law), `script.rs` (the DVUI script driver: `--script FILE`),
real `hosted.rs`; `tests/blitz/sched/` (the 12 DVUI scheduler apps with html views, 13 scripts,
goldens, `run.sh`, plus `search-real.txt`), `tests/blitz/fiberpf/` (Rust host on `boink-sched`),
`tests/blitz/scripted/`; `scripts/blitz.sh sched|fiberpf|scripted|bless-sched`, all in `test`.

- **Results.** All 13 sched scripts: seed 0 equals the golden, seeds 1–20 equal its steps, and the
  golden equals the DVUI suite's after removing step texts, the mount line and per-step counts
  (`run.sh` checks this parity on every run): every trace line, step number and end line is DVUI's.
  fiberpf: 26 runs (speed and dev); scripted: 3 programs.
- **Stack overflow trap: works.** corosensei's `CoroutineTrapHandler` from our SIGSEGV handler (on a
  64 KiB sigaltstack, fiber thread only) redirects a guard-page fault in Roc code to
  `Ret::Abandoned(GuardHit)`: only that task ends (`crashed: stack overflow`), siblings run, nothing
  else leaks (fiberpf modes 2 and 3, crash.txt `#overflow`). A fault while `in_host` is set (malloc,
  a hosted function) is the controlled fatal exit 3, as DVUI. With the canary off and a 4 MiB stack
  the fault lands in malloc at `--opt speed` (exit 3, as DVUI) but in Roc code at `--opt dev` (exit 0);
  the test accepts both there.
- **Deviations from section 4.** Stacks are 8 MiB (`BOINK_TASK_STACK_MB`) with a 256 KiB guard, mapped
  `MAP_NORESERVE` and trimmed with `MADV_DONTNEED` on release, not 256 KiB `DefaultStack`s: DVUI
  parity (deep Roc recursion in tasks). The scheduler is a separate crate so fiberpf and unit tests
  use it without the engine. No thread-local current task: one global scheduler, main thread only.
- **Engine exports added:** `boink_engine_defer_apply`, `boink_engine_act` (the acting handler or
  subscription: a task's owner and path), `boink_engine_anchor`, `boink_engine_first_node`,
  `boink_engine_running`, `boink_engine_keep_before` / `boink_engine_before_model` (R9 snapshots),
  `boink_engine_unmount` (the end check applies the root's REMOVE ops); `runAct` keeps the act.
- **Writes.** On a fiber: `write_compute` there (a crash in it abandons the task), `write_commit` via
  `call_on_main`. On the main stack inside an engine call (`Ctx.access!` in a handler): queued and
  applied with `defer_apply` right after that call. Task nodes: the SUB op of kind `task` is
  started (`boink_engine_fire`) after its ops were applied.
- **Task names** use the nearest `id` from the block's first DOM node up (no task node in the DOM);
  ports put ids where DVUI's ancestors had them (lists: `main#main`).
- **Real mode is minimal:** wall clock, timers, the 8 ms budget, watchdog and busy detector in time,
  the completion queue drained per turn, `wait_bound` for the M2 loop, stdout/stderr, `exit!`, env,
  routed requests. HTTP, WebSockets, files, processes are M4 (status 0 with a message); the
  simulation has all of them (scripted peer, virtual files, processes, chooser, clipboard).
- **Not ported:** DVUI's driver commands tied to its tree or widgets (`mark`/`kept`, `monkey`,
  `until`, `checks`, text selectors, `task_log`); none is used by the suites.
- **For M2:** the window loop calls `tasks::real_turn(max_ns)` with `wait_bound()` and gives
  `enable_real_with` a `completion::Waker::Func` over winit's `EventLoopProxy`; `view.rs` becomes the
  Blitz applier's sibling (same flush/start/law hooks); the html ports show `on("focus")` and
  `change` on checkboxes/selects/ranges must be delivered by the Blitz event router with DVUI's data
  ("true"/"false", the value); `Html.every` subscriptions need a host timer (unused by the suites).

### M2 (2026-11-21)

What exists: the Blitz dependencies in `host/Cargo.toml` (git rev `6636442` of `main`; blitz-dom
without `file-input`, `custom-widget`, ICU), `host/src/blitzview.rs` (the op applier), `router.rs`
(the event router), `shell.rs` (`ShellProvider` and the embedded-asset `NetProvider`),
`window.rs` (winit loop, Vello), `ui.rs` (what the window and the headless driver share:
`deliver`, `run`, `every` timers, `vello_cpu` paint), `uiscript.rs` (`app --boink-ui FILE`, the
headless Blitz driver); `examples/blitz/todos_l3/todos.roc` (+ `todos.css`, the generated `tw.css`);
`tests/blitz/m2/` (scripts and expected output for counter, lists, todos, ime, events, and
`events.roc`), `tests/blitz/manual/ime.sh`; `scripts/blitz.sh ui|run|window`, the `ui`
scripts in `test`, the CI step `blitz-window`.

- **Results.** 5 Blitz scripts pass with the render law after every step against the Blitz DOM
  and the text DOM (`--boink-check`), 0 live Roc allocations, no nodes left in `<body>`; 3 applier
  unit tests. Window [measured, release]: first frame 125 ms (Wayland), 145 ms (X11/XWayland) for
  the todos app; idle 3 s after it: 20 ms CPU / 2 frames (Wayland), 0 ms / 1 frame (X11).
  Screenshots: `.tmp/screens/blitz-m2/todos.png` (`vello_cpu`, from `todos.txt`),
  `todos-dark.png`, `todos-window.png` (the window's document, `--boink-screenshot`).
- **The text DOM stays.** `view::flush` applies every batch to `opdom` and to Blitz; the law
  compares both with `View.render` (the M0/M1 suites use only `opdom`, unchanged). The Blitz
  document exists only in the window and in `--boink-ui`, created before `engine::start` so it
  gets every op.
- **Applier details.** Templates are parsed (since Q0: in the namespace of the insertion parent, with a detached `svg`, `math` or `<template>` context element, one parse per template and namespace) by blitz-html's sink
  (`DocumentHtmlParser::parse_inner_html_into_mutator`), so `<tr>` and friends parse as in the
  browser; refs are walked by hand (`node_at_path` takes `u8` steps). REMOVE drops the nodes
  (`remove_and_drop_node_with`) and their listeners: a removed block never comes back (its
  handles go to the template's free list). PROP `value` keeps the editor when it already holds
  the value (caret, IME composition), BOOL `checked` also sets Blitz's checkbox state (its
  `set_attribute` parses only "true"/"false"). The canon skips children of void elements
  (Blitz gives `input type=submit` a text child).
- **`<style>` text is unescaped by the applier.** The engine (`compile.zig` `escape`) and
  `View.render` escape `<`, `>`, `&` in template text, but html5ever (the M2 applier's reader)
  reads `<style>` as raw text, so Tailwind's `syntax: "<length>"` reached Stylo as `&lt;length&gt;`. The web has the same bug
  (template `innerHTML`). Fix for the core (later): no escaping inside raw-text elements, in the
  engine and in `View.render`. **Fixed in M3** (12 M3).
- **Router semantics** (`router.rs`): data as `runtime.js`; `submit` and `change` synthesised;
  `focus` gets "true" and, on blur, "false" (the DVUI meaning the html ports use; the web gives
  the value); `key` subscriptions fire with `keyData` and prevent from their static flag;
  `window` subscriptions get events reaching the document plus `resize`/`focus`/`blur` of the
  window; `every` is a host timer in `view` (fired by the loop; `wait` in scripts); `port` and
  `url` subscriptions do nothing on the desktop. Blitz has no `<select>` and no range input, so
  their `change` cannot come yet (the sched ports deliver it by script on the text DOM).
- **Loop.** `run_app` with an `ApplicationHandler` wrapper that keeps the exit status;
  `about_to_wait` runs one turn (`ui::run` of the recorded events and due timers,
  `tasks::after_dispatch`, `tasks::real_turn(0)`, flush) and redraws only when ops were applied
  or Blitz asked (`HostShell::take_redraw`). The law runs in the window only with `--boink-check`.
  `--boink-exit-after MS` is the idle check (frames and CPU of MS after the first frame).
- **Stylesheets.** `<style>` in the view (Tailwind output imported as `Str`), `style`
  attributes, and `<link rel=stylesheet href=NAME>` served from `Desktop.add_assets!` (base URL
  `asset:///`; `events.roc` checks it). Tailwind's `dark` variant on an element below `:root`
  needs the preset's `--color-*` declared again under `.dark` (a custom property's `var()` is
  substituted where it is declared): `examples/blitz/todos_l3/todos.css` does it; the DVUI host avoided
  it by writing the roles on each window root.
- **`boink-window` (minimal).** The first top-level `boink-window` of a cloned block is the main
  window: its `title` (live), `width` and `height` (at creation) are used; `<title>` also sets
  the title (Blitz). Content outside it, more windows, `on_close`, the `Window` module: M6.
- **Not in M2:** AccessKit (M6), clipboard (M4), the cursor follows Blitz (`set_cursor`), a
  bundled font (system fonts; goldens wait for M3's bundled font), a `BOINK_RENDERER=cpu` fallback.

### M3 (2026-11-21)

What exists: the harness in `host/src/uiscript.rs` (`app --boink-ui FILE`; vocabulary in its
header: `size`/`resize`, `click`, `dblclick`, `hover`, `toggle`, `focus`, `type`, `submit`,
`key SPEC [N]`, `paste`, `ime ...`, `wheel`/`scroll`, `scheme light|dark`, `wait`, `until MS
expect ...`, `screenshot`, `dump rects`, and `expect` text, texts, value, checked, attr, noattr,
count, focus, nofocus, model, model-has, law, dom, title, ime, ime-area, visible, hidden, css,
selection, rect, scroll, rects FILE, pixels FILE [TOL] [PERMILLE]); `host/src/goldens.rs` (rect
dumps, PNG compare: a pixel differs above TOL per channel, default 32; at most PERMILLE per mille
may, default 5; the actual image goes to `.tmp/blitz/ui/actual/`); `host/src/fonts.rs` and
`host/fonts/` (the bundled font, its licence and how it was made); the Blitz patch set
`platforms/blitz/patches/blitz/` (8 patches, README); `scripts/blitz.sh sources`, `ui` over
`tests/blitz/m2` and `m3`, `bless` (`BOINK_BLESS=1` writes goldens);
`tests/blitz/m3/` (three apps: `forms.roc`, `layout.roc`, `keys.roc`, plus the todos and
counter examples; 21 scripts with expected outputs; `goldens/`: 9 rect dumps, 10 PNGs);
`packages/html/boink.css`.

- **Results.** 26 harness scripts pass headless (5 of M2, 21 of M3; 375 steps of M3, 194 of
  them expectations), with the render law after every step on the Blitz DOM and the text DOM, 0
  live Roc allocations, and every golden equal on a second run. Ported intents: DVUI
  `scripts/textsync` (typing, the caret across model rewrites, Enter, a model-owned checkbox,
  innermost click, a disabled button), `signup` (validation, a disabled submit, a submit starting
  a task), `layout`/`flexgrid`/`overlays`/`css`/`styled`/`todos`/`todos-look` (as rect, pixel and
  computed-style checks), `window/counter`, `window/todos`, `windows` (a Ctrl shortcut, the colour
  scheme), `windows-hidpi` (scale 2), `sched/search` (a debounced task in real time).
- **Deterministic rendering:** the bundled font only (every generic family maps to it; system
  fonts off), scale 1, 480x640 unless the script says, `vello_cpu`. Rects are client px with one
  decimal. At scale 2 Taffy snaps to device pixels, so rects differ by half pixels where text sets
  a height (`layout-2x.rects`).
- **Blitz patches** (README per patch; applied to `6636442`; none upstream, no PR or issue opened):
  0001 `submit` (+47 −7), 0002 `change` (+87 −43), 0003 focus on pointerdown (+28 −6), 0004
  placeholder painting (+42), 0005 blitz-shell IME capability (+8 −1; not used by our host),
  0006 `getBoundingClientRect` of a scrolled box (+6 −3), 0007 `disabled=""` not focusable
  (+2 −1), 0008 hit tests respect overflow clips (+14 −10). 0006–0008 are bugs the harness
  found. `cargo test -p blitz-dom` passes (137); `blitz-shell`, `dioxus-native-dom` and
  `blitz-vibey-script` check clean.
- **Router after the patches:** `submit` and `change` are Blitz's; the router prevents a
  submit's navigation, drops clicks on disabled controls (Blitz dispatches them), keeps the DVUI
  meaning of `focus` ("true"/"false"), and keeps one desktop extension: Enter in a field outside
  any form submits that field (the DVUI ports use it). Event order is now the browser's:
  `pointerdown`, then the field's `change`, `blur`, then `click`, `submit`
  (`tests/blitz/m2/events` re-blessed).
- **Raw text fixed in the shared engine:** `compile.zig` writes the text of `style` and
  `script` unescaped, `View.render` (and `TestHost`'s print) likewise (`View.is_raw_text`),
  `runtime.js` `build` and the text DOM read raw text up to the end tag; the applier's
  unescape is gone. The web had the bug in server renders: `examples/hydrate_l3` now has a
  `<style>` with a `>` selector, and `hydrate_l3_test` checks its text and that it applies.
  A text hole inside `style` works when it is the element's only child (its anchor comment is
  read as text and replaced); static text next to a hole there does not.
- **`accent-color`:** since Q4 (Stylo 0001, Blitz 0033) checkboxes and radios paint with it;
  `text-*` next to `accent-*` is no longer needed.
- **Tailwind's `dark` below `:root`:** not a Blitz bug (a custom property inherits its computed
  value in browsers too). Fixed by a preset: `packages/html/boink.css` with `@theme
  inline`; `examples/blitz/todos_l3/todos.css` uses it and lost its repeated `--color-*` block.
- **Deviations:** (1) DVUI's `tests/dvui/typing` is a compile-time suite of DVUI's typed props
  (`bad_*.roc` must fail `roc check`); it has no renderer-independent intent for `packages/html`,
  whose attributes are untyped. Its name's other meaning, keyboard typing, is what M3 ports
  (textsync, textedit, textarea, focus, IME). (2) DVUI window intents tied to DVUI widgets or
  multiple OS windows (`widgets`: slider, picker, split drag, file drop; `windows`: child
  windows) wait for `packages/ui` (M5) and `boink-window`s (M6); `dashboard` needs real HTTP (M4).
  (3) No fork; a local patch series (3.3). (4) Pixel goldens use a tolerance (vello_cpu's SIMD
  paths differ between CPUs); rects carry the exact checks.
- **For M4:** `HostShell` has no clipboard: Blitz's Ctrl+C/V in text fields call
  `ShellProvider::{get,set}_clipboard_text`, which do nothing now (the harness's `paste` is
  `UiEvent::Paste`); M4 should implement both over the `Clipboard` module's backend, with an
  in-memory clipboard headless (`clipboard "text"` / `expect clipboard` as DVUI). `AssetNet`
  refuses non-`asset:` URLs, so `<img src=https://...>` stays empty: decide whether
  `blitz-net`-style fetching goes through our HTTP thread pool. The harness's `wait`/`until`
  run the real loop (timers, the completion queue), so M4's IO suites can drive local servers
  (`tests/dvui/net/servers.py`) from `--boink-ui` scripts. `open_file_dialog` stays unused
  (synchronous); `File.choose!` needs our own dialog thread. Real-mode HTTP, WebSockets, files
  and processes still answer status 0 (M1).

### M4 (2026-11-21)

What exists: `host/src/hostio/` (the IO layer: `pool`, `http`, `ws`, `files`, `procs`, `watch`,
`stdio`, `desktop`, `tls`, and the wire tests `net_tests`), the real kinds wired into
`tasks.rs` (`io_wait` for operations with one completion, `ready_wait` for receive-type waits:
WebSocket receive, stdin lines, a child's lines and exit, watch changes), `host/src/run.rs`
(`app --boink-run [ARGS]`: the headless real runner with the DVUI exit check), `until MS expect` in
the task script driver, the task layer's lines (`clipboard`, `expect clipboard|running|conns`)
and `expect refused URL` in the harness, the clipboard in `HostShell` (Blitz's Ctrl+C, X, V);
`tests/blitz/real/` (the CLI ports `apps/{stdio,lines,tool,fsprobe,wsprobe}.roc`, the DVUI
real-host scripts on the sched apps, `search-ui.txt`, `run.sh`), `tests/blitz/net/run.sh`,
`tests/blitz/m4/` (`clipboard`, `images`); `scripts/blitz.sh real|net`, both in `test`.

- **Results.** Real suite 22 checks (`tests/blitz/real/run.sh`): stdio, lines (with empty
  input), tool (`exit!(3)` with three tasks running, R17 within 2.5 s), fsprobe, wsprobe over ws://
  and wss:// with every output equal to the DVUI golden, the exit check (0 live allocations, 0
  tasks, one thread, the fds of the start, 0 misused completions); the dashboard, search,
  uploads, checks, signup, chat and ticker scripts in real mode (chat and ticker over ws:// and
  wss://), the server's counts of aborted requests (3, 1, 1: cancellation shuts the socket down)
  and of the Close codes the apps sent (1001 for every scope end, wsprobe's 1000, none for the
  sockets the server closed), search-ui on Blitz. Wire tests 7 (`net_tests`: methods, headers,
  large, chunked and gzip bodies, redirect, `max_bytes`; 5 HTTPS requests at once; cancel in
  flight, timeout, network errors; 3 WebSockets x 1000 messages with HTTP at once; backpressure
  over 3000 messages and a canceled receive that loses nothing; fragments, Pings both ways,
  keepalive, Pong timeout, a 1 MB message; closing handshakes both ways, close-code and
  control-frame checks, refusal, a masked server frame (1002), `max_message` (1009)). Harness
  scripts +2 (`m4/clipboard`, `m4/images`). The roc-websocket feature records (`WebSocket.ops`)
  are what wsprobe drives: every kind and status matches the DVUI adapter's golden.
- **What is real:** kinds 1 (HTTP(S), ureq 3 + rustls/ring, system roots or the compiled-in
  Mozilla set, plus `BOINK_CA_FILE`), 10 and 11 (stdin reader, stdout/stderr writer thread in
  `--boink-run` and the window, R16), 16 (digests), 20 to 28 (tungstenite 0.30, one thread per
  connection, non-blocking after the handshake, `poll` on the socket and an eventfd), 30 to 38
  (files, atomic write, watch), 35 (chooser), 40/41 (clipboard), 45/46 (xdg-open, notify-send: children on their own, OP3),
  50 to 56 (processes in their own group, SIGTERM then SIGKILL after 2 s, a pidfd to reap at
  once). Status 0 "milestone M4" answers are gone. R6/R7: a canceled wait cancels its operation;
  a task that ends in a wait (abandoned) cancels it too. R17: `tasks::shutdown` cancels the tasks,
  then `hostio::stop` closes the connections left (1001), kills children, flushes output and
  joins every thread (connection threads get until 1.8 s to finish their closing handshakes).
- **Decisions.** Remote images: 6.5 [decided by the user]. Clipboard: `arboard` (X11, Wayland
  data-control, else XWayland's) in a window, opened at first use; the app's own in-memory
  clipboard everywhere else (`--boink-run`, the script drivers, the harness), so no test touches
  the user's clipboard; one clipboard for kinds 40/41 and text fields. winit 0.31's data
  transfer was not used: it is asynchronous through window events, while kind 40 and Blitz's
  `ShellProvider` want an answer now. Dialogs: rfd (xdg portal, zenity fallback) on a thread of
  its own, never joined (a dialog cannot be interrupted; a canceled one's answer is dropped);
  `BOINK_CHOOSER` answers in tests and headless; manual check only.
- **Deviations.** (1) A peer's Close is echoed by tungstenite at once, not after the app read the
  messages still queued (DVUI); nothing the suites see. (2) tungstenite fails a handshake when a
  subprotocol was offered and the server picked none (browsers accept it). (3) Every HTTP request
  has its own ureq `Agent` (shared connector, so the TLS configuration is built once) so a cancel
  can shut exactly its socket down: no keep-alive between requests; the timeout counts from the
  start of the exchange, not from the submit. (4) The watch is raw inotify plus the DVUI polling
  fallback (needed: this machine's inotify instances run out), not `notify`; changes are a diff
  of the directory listing (size, mtime, inode), so both paths mean the same. (5) The test TLS
  certificate is a CA plus a leaf: rustls refuses a self-signed CA certificate as a server's own
  (DVUI's single certificate). (6) Not ported: `pureloop` (the pure-loop stop is a scheduler
  timer signal, R15, not IO), DVUI's log file, `--boink-trace=FILE.json` and crash file, and the
  KeyUpdate case (it tested DVUI's own TLS records; rustls handles KeyUpdate). (7) The script
  drivers print synchronously (their own output is on stdout); only `--boink-run` and the window
  use the writer thread. (8) `BOINK_WS_KEEPALIVE_MS` sets the keepalive and Pong timeout (default
  30 s; the wire tests use 300 ms).
- **Fixes on the way.** The simulation's WebSocket `by` codes were swapped (Us 0, Peer 1);
  `WebSocket.roc` and DVUI use Peer 0, Us 1, Transport 2. The simulation's clipboard is now the
  same in-memory clipboard.
- **For M5.** Lists: `each_window` culling in the engine (web too) is still the open item of 8.4;
  the harness can measure it (`resolve` time per step) once the engine has it, and the scroll
  subscription it needs is in Blitz (`scroll` events). Components (8.3): Blitz still has no
  `<select>`, so `Select` is first; dialogs and menus are in-window layers (native popups stay
  out of v1); the clipboard and `File.pick_*` exist for the components that need them (a table's
  copy, a colour picker's hex field).

### M5 (2026-11-21)

What exists: list culling `Lift.each_window` / `Html.each_window` (`packages/core/Lift.roc`,
`packages/html/Html.roc`), the components package `packages/ui` (`Ui.roc`, `ui.css`), the effect
`Ctx.focus!` / `Ctx.focus_last!`, event data for `scroll` and `pointer*`, Blitz patch 0009,
`examples/biglist_l3` (100k rows; plain CSS and Tailwind stripes) and `examples/widgets_l3`, the
harness lines `bench wheel SEL DY N`, `pointer SEL FX FY`, `drag SEL FX FY TX TY`,
`tests/blitz/m5/` (10 scripts, goldens `biglist-look`, `ui-closed`, `ui-select`, `ui-menu`,
`ui-tree-table`, `ui-dialog`), `tests/e2e/biglist_l3_test.roc` and `widgets_test.roc`.

- **Culling design: the window is model state, not engine state** (deviation from 8.4, which put
  it in the engine). `Html.each_window(attrs, lens, key, win_lens, row_view)` renders a scroll
  container whose children are a top spacer, the rows `start..end` (visible rows plus an overscan
  of 4 each side) and a bottom spacer, all from the model: `Lift.Window = { top, height, row,
  overscan, stripe, focus, focus_at }` sits behind a lens like any other state, and the container's
  `scroll` handler (data "TOP HEIGHT", write mode 4, so the rows that stay are not refreshed)
  writes `top` and `height`. Why: the render law (live DOM == `View.render(model)`) and SSR keep
  holding (the window is part of the model, so a render from the model gives the same rows), the
  TestHost tests it like any view, and the Zig engine needed **no change**: rows are an `Each`
  with keys, so a scroll by one row is one insert and one remove (7 writes in TestHost: the row,
  two spacer heights, the fillers), and kept rows keep their nodes, focus and typed text. Row
  handlers see the absolute index (`item_at` with the window's start added), so `update_at` writes
  the right item. Fixed row height (`row` px) only; measured heights are not done.
- **Focus.** A row that holds the focus stays mounted while it scrolls out (`focusin` / `focusout`
  record its key and index): it is placed at its true position with a gap spacer between it and
  the window (`Above` / `Below`), so Tab from it goes to the next row and its caret and text stay.
  The pin is dropped when the focused key is no longer at that index (the list changed).
- **Parity (`:nth-child`, Tailwind `even:` / `odd:`).** A row's sibling position must follow its
  list index, not its place among mounted rows. The window keeps it: the top spacer is followed by
  `win_fill(start, stripe)` zero-height filler elements, so the spacer plus fillers count
  `1 + (start mod stripe)` elements and row `i` is always child `i + 1 + k*stripe`; the focus gap
  is padded the same way. With the default `stripe: 2`, `nth-child(even|odd)` and Tailwind
  `even:`/`odd:` work with no markup; `stripe: 6` makes every `nth-child(An+B)` with A dividing 6
  (2n, 3n+1, 6n) right; in general A must divide `stripe` (A = 4 needs `stripe: 4` or 12).
  Limits: `nth-last-child` / `nth-last-of-type` are not kept (the bottom spacer is one element);
  siblings before the list shift it as they would an unwindowed list; `nth-of-type` needs the
  spacer tag to be the row tag (`Html.window_rows` takes it; `each_window` uses `div`). Tests:
  TestHost (stripes 2 and 6, scrolls 10/30/70/250 px, both pins), harness (`biglist.txt`: 1, 3, 5
  row scrolls, logical rows checked by colour, plain CSS and Tailwind), e2e (`biglist_l3_test`: the
  same in Chromium). A mutant with no fillers fails 5 TestHost tests.
- **Numbers** (`bench wheel`, vello_cpu, 640x720, median per wheel step). 100k rows culled:
  event 0.53–0.65 ms (0.4 ms of it is the example's O(n) status line, 0.10 ms at 10k), `resolve`
  0.18–0.37 ms (max 0.66), paint 0.64–0.69 ms, 63 blocks. Unculled 10k: `resolve` 14.6 ms (p90 16,
  max 20), paint 15.5 ms, 10,002 blocks; 1k: 0.30 ms. Target (resolve < 2 ms at 100k) met. Web:
  100k rows, scrollHeight 2,400,000 px, a few dozen rows in the DOM.
- **Components** (`packages/ui`, Roc + plain CSS, `--ui-*` custom properties, restylable with
  Tailwind; same code on web and desktop): `select` (WAI-ARIA select-only combobox:
  `aria-activedescendant`, arrows, Home/End, PageUp/Down, typeahead, Enter/Space, Escape, outside
  click), `menu` (menu button: Enter/Space/ArrowDown open and focus, wrap, Escape/Tab close and
  give the focus back), `dialog` (modal: backdrop, focus guards that wrap Tab both ways, Escape,
  the focus back to the opener), `slider` (role slider, pointer down/drag, arrows, PageUp/Down,
  Home/End, step), `color_picker` (saturation/value area and hue bar with pointer and keys, hex
  field with a draft), `tree` (role tree: arrows expand/collapse/move, Home/End, Enter selects),
  `table` (sortable headers with `aria-sort`, resizable columns by drag and keys, culled body
  through `window_rows`, `aria-rowcount`). Blitz has no `<select>` and does not paint or operate
  `<input type=range>` (only its accessibility role), so both are components. Glyph arrows are
  CSS triangles: the bundled font has no ▾▸▲▼.
- **New effect `Ctx.focus!(ctx, selector)` / `focus_last!`.** Components move the focus after
  an update. Web: the out port `boink.focus` in `runtime.js` focuses in a task of its own
  (`setTimeout 0`: a microtask let the rest of the key press, `keypress`/click from Enter, reach
  the newly focused button). Desktop: host call 49 queues it; `ui::run` applies it after the
  pending event and flushes the resulting focus/blur through the router.
- **Event data** (both hosts): `scroll` gives "TOP HEIGHT" (scrollTop, clientHeight), `pointer*`
  give "CX CY OX OY W H" (client point, point in the target's border box, box size; rounded).
  `m2/events`, `m3/focus`, `m3/scroll` re-blessed for it.
- **Blitz.** Patch 0009 (keyboard activation: Enter clicks a focused button on keydown, Space on
  keyup after a Space keydown on the same control; buttons, checkboxes, radios). Found, not
  patched (patches README): a `position: fixed` box inside a z-indexed fixed layer is hoisted to
  the root stacking context, so the layer hides it from hit testing; a transformed fixed box is
  hit-tested away from where it paints. `packages/ui` avoids both (dialog and backdrop are fixed
  siblings; the dialog is centred by width). Blitz's `clientHeight` of a bordered scroller is
  the border box height (240 for a 240 px box with a border).
- **Results.** Harness: 38 scripts pass (`scripts/blitz.sh ui`), 10 new in m5. TestHost: 13
  Html expects (5 windowing, parity), 8 Ui expects (`zig build test` runs `packages/ui` now). e2e:
  `biglist_l3_test`, `widgets_test` pass in Chromium with real keyboard and mouse.
- **For M6.** Multiple windows: the components keep everything in-window (no OS popups), so a
  second window is only the host's; `Ctx.focus!` names a selector, not a window. Accessibility:
  every component sets WAI-ARIA roles and states (`combobox`, `listbox`/`option`, `menu`/
  `menuitem`, `dialog` + `aria-modal`, `slider` + `aria-value*`, `tree`/`treeitem` +
  `aria-expanded`/`aria-level`, `table`/`row`/`columnheader` + `aria-sort`); Blitz's AccessKit
  mapping (`accessibility.rs`) should be checked for these roles and for `aria-activedescendant`
  with the AT-SPI script (`tests/dvui/a11y/atspi.py`), the spacers are `aria-hidden`.

### M6 (2026-11-21)

What exists: several windows (`host/src/blitzview.rs`: `Blitz`, one document per window and one
handle table; `window.rs`: one OS window, renderer and AccessKit adapter per document; `ui.rs`:
events, subscriptions and focus per window, `close_request`), the `Window` module
(`platforms/blitz/Window.roc`, exposed by `main.roc`), accessibility (`host/src/a11y.rs`,
Blitz patches 0010 to 0014), the harness lines `close [SEL]`, `expect windows N`, `expect title
SEL "t"`, `expect winsize SEL W H`, `examples/blitz/windows_l3/windows.roc` with
`tests/blitz/m6/windows.scm`, `tests/blitz/a11y/` (`check.py`, `run.sh`), the release SDK
`scripts/package-blitz.sh` (`sdk`, `smoke`, `sizes`), the `dist` profile, a hermetic C runtime
(`scripts/blitz.sh crt_files`), `scripts/blitz.sh windows|a11y`, and the CI steps
`blitz-windows`, `blitz-a11y`, `blitz-release-smoke`.

- **Windows.** A handle is `(window, NodeId)`; an op goes to the document of the handle it
  names (CLONE/MOVE: `before`; the end of the root is the main `<body>`), in runs of one
  `mutate()` per document. The first `boink-window` cloned into the main document is the main
  window (content stays in place); every other one gets a document, its slot anchor moves to
  that document's `<body>` (the run ends after such a clone, so the content cloned next lands
  there), and its element stays where the view put it as the attribute holder. Removing an
  element closes its window and the windows inside it; the main window's element gone ends the
  app (exit 0); the window manager's close runs `on_close`, else ends the app (main) or does
  nothing (others, with one warning; DVUI's behaviour). Attributes are live: `title`, `size` or
  `width`/`height`, `min-width`/`min-height`, `max-width`/`max-height`, `x`/`y` (ignored by
  Wayland compositors), `resizable`. The render law puts each window's `<body>` in place of its
  element's content, so `View.render` and the text DOM are unchanged. **The engine and the
  shared packages needed no change.** Each window is a document of its own, so a window's
  stylesheets go inside its content (CSS outside it does not reach it; on the web the one page
  has them all).
- **Events per window.** winit's `WindowId` picks the document; pointer state is per window;
  the `key` and `window` subscriptions of a block fire for events of the window its first node
  is in (Ctrl+S in a child window runs the child's shortcut, DVUI batch 3B).
- **Focus with several windows (decision).** `Ctx.focus!(selector)` looks in the window whose
  event runs first, then in the others (the main one first); a match in another window gets the
  focus there and that OS window is raised (`focus_window`). `Window.focus!(selector)` (call
  kind 57) raises the window showing the first match (a `boink-window` id names its window). No
  shared-file change: the selector stays a selector.
- **Accessibility.** One `accesskit_xplat` adapter per OS window, made before the window is
  shown (macOS/Windows need that), dormant until an assistive technology asks; the tree is sent
  after each frame. The host names the window node by its title, adds Click to every node with a
  `click` handler and SetValue to text fields, and runs action requests in the turn: Click (a
  `click` at the node, default action included), Focus, Increment/Decrement (arrow keys),
  SetValue text (value + `input`), SetValue number (arrow keys until `aria-valuenow` is the
  value). Patches: 0010 ARIA states and roles (`aria-checked`/`-pressed`, `aria-value*`,
  `aria-sort`, `aria-modal`, `aria-activedescendant`; `table`, `cell`, `switch`, `searchbox`,
  `separator`), 0011 native state, actions and bounds, 0012 accessible names (accesskit_consumer
  names a node from labelled-by nodes only when they are Labels, so Blitz's text-run labels left
  every button unnamed), 0013 character lengths of text runs (without them any screen reader's
  first GetText **panicked the app**), 0014 a text run for a text field's editor text (Text and
  EditableText on AT-SPI). `cargo test -p blitz-dom` (without system fonts: 130 pass, the same 2
  fail at 0009 as at 0014, they need system fonts). `packages/ui`'s select is named by its
  chosen label (`aria-label`), the todos example's checkboxes and remove buttons by their todo.
- **AT-SPI check** (`tests/blitz/a11y/run.sh`): counter, todos (`todos milk eggs`), widgets,
  windows in real windows; 158 nodes; roles, names, states (focusable, checkable/checked,
  selectable/selected, modal, editable), values (slider, separator, min/max), text; presses
  (buttons, check box, column header sorts, combobox opens, option chooses, dialog opens modal),
  SetTextContents on an entry, SetCurrentValue on a slider; three windows as three frames, one
  closed and the app quit over AT-SPI. **It runs in a private D-Bus session with
  `GSETTINGS_BACKEND=memory`**: turning AT-SPI on (`org.a11y.Status IsEnabled`) through the
  user's bus is a session-wide setting change, and the a11y bus launcher stores it in GSettings
  (dconf) even on a private bus; `run.sh` fails if the user's dconf file changed.
- **Packaging.** `scripts/package-blitz.sh sdk` builds the host with the `dist` profile
  (opt-level "s", fat LTO, one codegen unit, opt-level 3 for fearless_simd, vello, vello_cpu,
  taffy, harfrust, skrifa, parley, boink-sched; source paths remapped), strips the archive's debug
  info, and lays the SDK out as the repository (`platforms/blitz` with `targets/x64glibc`,
  `examples/blitz`, `examples/widgets_l3`), so an example names the platform by the same
  relative path. The SDK holds no Roc package (one-core rule, PK3): core, html and ui are the
  release's URL bundles (`roc-boink-core`, `roc-boink-html`, `roc-boink-html-widgets`), and
  the platform, its flavors and the examples name them by the URLs of `scripts/release.sh`'s
  `manifest.json` (`RELEASE_DIR`, default `dist/VERSION`). A missing manifest, one of another
  version, one without those bundles, a bundle that is not in the release directory or not
  the manifest's bytes, and a staged header with a path to a package each fail the packing.
  An SDK user's first build downloads the bundles; then Roc's cache serves them. The smoke
  builds from a fresh Roc cache, primed with the bundles from a server of the release on
  127.0.0.1 as `release.sh` does (ci step `blitz-release-smoke` makes that release with `zig
  build release`), so the bytes it tests are the bytes shipped. The C runtime is now hermetic
  for development and release alike: Zig's `Scrt1.o` and glibc 2.31 stubs (`libc.so.6`, `libm.so.6`, `libpthread.so.0`, `libdl.so.2`, `librt.so.1`,
  `libld.so.2`, `libc_nonshared.a`) and LLVM's `libunwind.a` (no `libgcc_s`, no crti/crtn, no
  file from the build machine's C library). Executables need libc, libm, libpthread, libdl,
  librt only; the newest glibc symbol they use is 2.30. `smoke` unpacks the archive and builds
  counter, todos, windows and widgets with `PATH` holding `roc` only, runs the counter's M0
  script and todos' harness script against their expected output, opens the widgets' dialog, checks NEEDED, debug info and
  build-machine paths, and opens the windows example with a display.
- **Sizes** (x86_64, Blitz 6636442 with 14 patches):

  | | `libhost.a` | counter | counter, stripped |
  |---|---|---|---|
  | M5 (release profile, no AccessKit) | 180.1 MB | 39 MB | – |
  | M6 release profile (AccessKit, accesskit_unix + zbus) | 205.2 MB | 47.6 MB | 29.7 MB |
  | M6 `dist` profile | 61.2 MB | 27.9 MB | 19.4 MB |
  | M6 `dist`, archive debug info stripped (the SDK) | 53.7 MB | 23 MB | 19 MB |

  The SDK archive is 13 MB (gzip). The `dist` build takes about 3.5 min and 2.5 GB.
  `opt-level = "z"` gives nothing over "s" (61.7 MB archive). Feature trimming measured, not
  done: wgpu builds only Vulkan and GL on Linux (dx12/metal/webgpu are cfg'd out; GL is the
  fallback the design keeps); the image codecs (png, jpeg, gif, webp: about 0.25 MB) and resvg
  (tiny-skia, usvg: about 0.6 MB) come from `anyrender_svg`'s default features through
  `blitz-paint`'s `svg`, and woff2 (brotli, 0.17 MB) from `blitz-dom`'s `woff`: trimming them
  needs patches to Blitz's manifests for about 5% of the stripped binary. The largest parts are
  Stylo (1.9 MB of code), core/alloc/std, naga (0.8 MB), wgpu, harfrust, AccessKit + zbus
  (0.85 MB), winit's Wayland and X11 backends.
- **Deviations.** (1) No `Window.close!`/`set_title!`: unmounting closes, `title_of` sets the
  title (the model owns window state; DVUI did the same). (2) Each OS window has its own
  `VelloWindowRenderer`, so its own wgpu device: three windows took 880 ms to the first frame on
  Wayland (330 ms on X11) against 125 ms for one; a shared device is the fix (anyrender_vello
  has none yet). (3) accesskit_unix 0.24 maps no expanded/expandable state, sort direction or
  active descendant to AT-SPI: they are in the AccessKit tree (patch 0010), the AT-SPI check
  cannot see them; only AT-SPI's `click` action is reachable (Increment/Decrement are not AT-SPI
  actions; SetCurrentValue is used instead). (4) The `aria-hidden` spacers of culled lists still
  appear on AT-SPI as unknown nodes (AccessKit's hidden flag is not filtered by the adapter).
  (5) `roc build` does not strip: the SDK README says to `strip` before shipping.
- **For M7 (macOS, then Windows).** `accesskit_xplat` has macOS and Windows adapters, made
  before the window is visible as M6 already does; winit's live-resize loops call the turn
  re-entrantly (5.2), now with several windows. The hermetic C runtime is Linux-only: macOS links
  with the SDK's `libSystem` (Zig ships the stubs) and Windows needs an MSVC CRT story; `main.roc`
  needs a target per OS. fibers (`boink-sched`) are x86_64 Linux mmap code: corosensei covers
  AArch64 and Windows, the guard-page handler does not. The window tests need a per-OS
  equivalent of AT-SPI (macOS NSAccessibility via `osascript`/AX API, Windows UIA) to keep the
  a11y check. `CloseRequested` on macOS also comes from Cmd+Q (app-level), which should map to
  the main window's close.

### M7 (2026-11-21)

Done on Linux only: there is no Mac, Windows machine or runner. Everything portable is built and
tested on Linux; the host is cross-built for Windows, AArch64 Linux and macOS from Linux; the
runs that need each OS wait as one command each in `tests/blitz/README-os.md`.

What exists: per-OS code in the scheduler (`sched/src/fiber.rs`: stacks with `mmap` on Unix,
`VirtualAlloc` with a guard region on Windows; `guard.rs`: the guard handler as `SIGSEGV`/`SIGBUS`
on Linux and macOS, a vectored exception handler on Windows; `sched.rs`: the clock), the host's
OS layer (`hostio/os.rs`: the wake primitive, socket waits, file stamps; `hostio/procs_portable.rs`:
processes on Windows), the app-level quit (`quit.rs`), the no-reentrancy gate (`reentry.rs`),
`main.roc` targets `arm64glibc`, `x64mingw`, `arm64mac`, `x64mac`, the cross toolchain
(`platforms/blitz/cross/`: `zigcc.sh`, `macsyms.py`), `scripts/blitz.sh cross` and
`windows-bundle`, one GPU device for all windows (`patches/anyrender/0001`), the a11y check
isolated from the user's session, the macOS and Windows accessibility checks
(`tests/blitz/macos/`, `tests/blitz/windows/`), the harness line `quit` with
`tests/blitz/m7/quit.scm` and `quit-exit.txt`, and the CI step `blitz-cross`.

- **Targets and ABI (decision).** Windows is `x86_64-pc-windows-gnullvm`: UCRT, LLVM's libunwind
  and compiler-rt, the same runtime as Zig's `x86_64-windows-gnu` (which builds the engine) and as
  roc's `x64mingw` link (lld-link with Zig's mingw files). MSVC would need Microsoft's CRT and SDK
  (a download under Microsoft's licence, no cross linker story from Linux) and a second runtime
  next to Zig's; gnullvm needs `rustup target add` only. The executable needs only system DLLs
  (kernel32, user32, the `api-ms-win-crt-*` UCRT forwarders, …); nothing to ship. macOS is
  `aarch64-apple-darwin` and `x86_64-apple-darwin` with deployment target 11.0. **arm64 Windows
  is not done**: corosensei has no AArch64 Windows support (no trap-handler registers and no TEB
  stack fields there), so the fibers need work beyond a cfg; `aarch64-pc-windows-gnullvm` is
  mapped in `build.rs` and `zigcc.sh` for when it has.
- **Linking per OS.** `main.roc` lists every input per target. Linux AArch64 takes the same
  hermetic glibc 2.31 files as x86_64 (`crt_files DIR aarch64`). Windows: `crt2.obj` (the mingw
  start file: `mainCRTStartup`, `atexit`), `libhost.a`, the app, `unwind.lib`, `libmingw32.lib`,
  Zig's `zigc.lib` and `compiler_rt.lib`, and the import libraries of the system DLLs and UCRT
  forwarders; `scripts/blitz.sh` copies them from the link line Zig prints for a test program
  (`mingw_files`), as `crt_files` does on Linux. macOS: `libhost.a`, the app, and the `.tbd`
  stubs of `libobjc`, `libiconv` and AppKit, ApplicationServices, Carbon, CoreFoundation,
  CoreGraphics, CoreText, CoreVideo, Foundation, Metal, QuartzCore, Security; roc links
  `libSystem` from its own embedded stub; `scripts/blitz.sh host` on a Mac copies the others
  from the SDK (`xcrun --show-sdk-path`), never shipped and never downloaded here.
- **compiler-rt per target.** The crt check (`scripts/blitz-crt.py`) reads ELF, COFF and Mach-O
  through `llvm-nm` (rustup's `llvm-tools`) and passes on all five targets. On Mach-O Zig's
  compiler-rt routines are **strong** (228 of them; ELF and COFF have them weak) and clashed with
  Rust's 28 strong ones, so `build.rs` builds the engine with `-fno-compiler-rt` on macOS (the
  routines come from Rust's compiler_builtins); Zig still calls `___zig_probe_stack` on x86_64
  macOS, which `lib.rs` aliases to libSystem's `___chkstk_darwin` (same contract).
- **Cross builds** (`scripts/blitz.sh cross`, CI `blitz-cross`): Zig is the C compiler,
  archiver and linker for every target through `cross/zigcc.sh` (linked as `<target>-cc` and
  `-ar`; it drops or maps the flags rustc and cc-rs pass that Zig rejects or that name a
  library Zig's runtime lacks). Per target: the scheduler's unit-test binary is linked (it waits
  for a run on that OS), `libhost.a` is built, the counter is linked by `roc build --target=`,
  and the crt check runs. Results:

  | target | `libhost.a` | counter | crt |
  |---|---|---|---|
  | x86_64-pc-windows-gnullvm (`x64mingw`) | 159 MB | `counter.exe` linked, 35 MB, PE32+ x86-64 | pass |
  | aarch64-unknown-linux-gnu (`arm64glibc`) | 190 MB | linked, 45 MB, ELF AArch64 | pass |
  | aarch64-apple-darwin (`arm64mac`) | 98 MB | link stops at libobjc and the frameworks | pass |
  | x86_64-apple-darwin (`x64mac`) | 102 MB | link stops at libobjc and the frameworks | pass |

  For macOS `cross/macsyms.py` classes every undefined symbol of `libhost.a` against roc's
  libSystem stub: arm64 831 external symbols, 260 in libSystem, 571 in libobjc and the frameworks
  (among them Security's `SSL*`, `CMS*`, `Authorization*`, from the `security-framework`
  crate that `rustls-native-certs` uses for the system roots), 0 other; x86_64 833, 261, 572, 0. So the Mach-O executable needs exactly the SDK's
  stubs. The Windows build takes about 1:45 and 2.3 GB.
- **Fibers per OS** (`boink-sched`): Linux keeps its behaviour (same mmap with `MAP_NORESERVE`,
  `MADV_DONTNEED` trim, `mincore` depth; all suites unchanged). macOS uses `MADV_FREE` and catches
  `SIGBUS` as well as `SIGSEGV` (a guard hit on Apple is either). Windows reserves the stack with
  `VirtualAlloc`, commits the top 64 KiB, and keeps `PAGE_GUARD` pages below the committed part as
  Windows' own stacks do (the stack grows on demand); the fault-to-abandon path is a vectored
  exception handler that takes `EXCEPTION_STACK_OVERFLOW` or an access violation in the guard on
  the fiber thread and redirects the context to the abandon trampoline (corosensei's trap
  support; x86_64 registers). The TEB stack fields are switched with the fiber
  (`teb_fields`/`update_teb_fields`). Unit tests run on Linux; the Windows and macOS test binaries
  are linked, **not run**.
- **Host OS layer.** The wake (Linux `eventfd`, other Unix a non-blocking pipe, Windows a
  loopback UDP socket connected to itself, waited with `WSAPoll`), file stamps (mtime and
  inode; on Windows mtime only, so a rename over a file with the same mtime and size is not
  seen), socket waits for the WebSocket client. File watches use inotify on Linux and polling
  (`POLL_MS` = 100 ms) elsewhere (no FSEvents/ReadDirectoryChangesW yet). **Processes on
  Windows** (`procs_portable.rs`, same API) run on std threads: no process groups and no grace
  period, so cancel is `TerminateProcess` of the child only (grandchildren survive). It is
  compiled into the Linux unit tests too (its tests run there).
- **The app-level quit** (`quit.rs`): on macOS Cmd+Q, the Dock's Quit and logout terminate the
  application; winit 0.31 installs no application delegate, so AppKit would end the process
  without the main window's `on_close` (R17). The host installs a delegate whose
  `applicationShouldTerminate:` cancels and requests a quit; the next turn treats it as the
  window manager's close of the main window (its `on_close`, else the app ends with exit 0). The
  harness line `quit` drives the same path on Linux (`m7/quit`: windows example with two
  windows, `on_close` runs twice and the app stays; `m7/quit-exit`: the counter ends). The
  delegate itself is cross-compiled, **not run**.
- **Reentrancy with several windows** (`reentry.rs`): winit 0.31 already serializes handler calls
  (AppKit queues, Win32 buffers, and winit panics on true re-entry), so live resize does not
  re-enter us. The host states the rule anyway: every `window_event` and `about_to_wait` goes
  through one gate for all windows; an entry made inside another one is deferred in order to the
  end of the outermost one and nested turn requests coalesce. Unit-tested on Linux (interleaved
  events of two windows, turns); the exit report counts deferred entries (0 so far).
- **One GPU device for all windows** (`patches/anyrender/0001`, upstream-first, applied by
  `scripts/blitz.sh sources` to the crates.io crate with its SHA-256 checked):
  `VelloSharedContext` shares the wgpu instance and, per adapter that can present to the
  surface, one device and one vello renderer (compiled pipelines). Measured on this machine
  (`BOINK_LOG_TIMING=1`, five runs each, the same build with `BOINK_SHARED_GPU=0` as "before"; the
  last window's first frame for the windows example's three windows):

  | | 3 windows, before | 3 windows, shared | 1 window, before | 1 window, shared |
  |---|---|---|---|---|
  | Wayland | 371–418 ms (median 375) | 273–331 ms (median 294) | 139–171 ms | 152–181 ms |
  | X11 | 279–365 ms (median 289) | 183–201 ms (median 188) | 118–141 ms | 108–145 ms |

  The renderer of a second and third window now takes 7–11 ms (Wayland) or 2–4 ms (X11) against
  30–80 ms each before; one window is unchanged within noise. (M6 recorded 880 ms for three
  windows on Wayland: that build also created each window's adapter and instance; the
  measurement here splits the remaining time.) **What is left on Wayland is window creation**:
  `create_window` takes 165–200 ms per window there (X11: a few ms), most likely sctk-adwaita's
  client-side decorations, which run `dbus-send` (a portal color-scheme query with a 100 ms reply
  timeout) and `fc-match` for every window. Not changed (winit's default CSD; a fix belongs in
  sctk-adwaita: query once per process).
- **dconf finding.** The user saw `org.gnome.desktop.interface toolkit-accessibility` and dconf
  changed after CI runs. strace of the M6 `blitz-a11y` step showed **no write to dconf from that
  step**, but it was not isolated enough: winit's `dbus-send` color-scheme query activated
  xdg-desktop-portal, the document portal (which ran `fusermount3` on the user's
  `/run/user/1000/doc`), xdg-desktop-portal-gnome and gnome-control-center's shortcuts provider
  on the private bus, and the AT-SPI bus socket was made in the user's runtime directory. The
  writer is most likely the DVUI step `dvui-test-window` (`tests/dvui/window/run.sh` →
  `tests/dvui/a11y/atspi.py`): it sets `org.a11y.Status IsEnabled` on the **user's** session bus
  and restores it, and the bus launcher persists both to GSettings (dconf); a run killed in
  between leaves it on. **Confirmed in the M7 CI run:** `~/.config/dconf/user` was written at
  19:32:05.66, the last moment of `dvui-test-window` (its log's last write 19:32:05.70), and not
  by any later step (`blitz-a11y` ran after it with the dconf check passing). Both checks now run in the same private
  session, `tests/dvui/a11y/private-session.sh` (shared; the DVUI fix counts as a bug fix of the
  frozen platform): `env -i` with a private HOME, XDG directories and runtime directory, a bus
  config whose only service is the AT-SPI launcher (no portals can start),
  `GSETTINGS_BACKEND=memory`, no display for the bus, and a failure when the user's dconf file's
  mtime or SHA-256 changed. `check.py` and `atspi.py` refuse to run outside it (`atspi.py` also
  refuses to set `IsEnabled`), `tests/dvui/window/run.sh` also checks dconf over the whole step,
  and Python runs with `-B` (the import of `atspi.py` rewrote the tracked `.pyc`). Under strace
  only the private bus, launcher and registry ran and no file outside `.tmp` was written.
- **dvui-test-window flake.** Its `todos (x11)` and `todos-tw` failures in the first M7 CI run
  were key presses from the live desktop (`input text_input#new a`, `m`, a space: none is in
  the scripts) reaching the newly focused X11 test window; the step passed on reruns. A scripted
  DVUI run (`--input`) now drops SDL's key and text events (`platforms/dvui/host/loop.zig`
  `scriptedKeyFilter`; its keys come from the script through DVUI's event API, the pointer stays
  live for `realinput.py`).
- **Scripts per OS.** `scripts/blitz.sh` runs under macOS's bash 3.2 and BSD tools: the target
  from `uname`, `shasum` for `sha256sum`, a perl `timeout` shim on PATH, no `find -printf`, no
  `date +%N`, no empty arrays under `set -u`; `a11y` on macOS runs the AX check. Windows has no
  shell path: `scripts/blitz.sh windows-bundle` cross-builds every harness app and zips them with
  the scripts, expected outputs, goldens, the scheduler's tests and `run.ps1` / `uia-check.ps1`.
- **Unverified (needs each OS).** Everything that runs on macOS or Windows: the fibers and guard,
  the harness suite and goldens (Vello CPU raster and the bundled font should match, the pixel
  goldens' tolerance is untested across OSes), window smoke, AccessKit's macOS and Windows
  adapters with our patches, the quit delegate, rfd's dialogs (modal on macOS: they block the
  loop while open, as winit allows), clipboard, processes, polling watches, and the AArch64 Linux
  binaries.
- **Deviations.** (1) gnullvm, not MSVC (above). (2) No arm64 Windows (corosensei). (3) Windows
  processes without groups or grace. (4) Watches poll off Linux. (5) `-fno-compiler-rt` and the
  `___chkstk_darwin` alias on macOS. (6) No CI runners per OS (the milestone's exit criteria
  "suite passes on each OS" are open): cross builds in CI instead, per-OS runs documented. (7)
  Wayland window creation stays at about 170 ms per window (sctk-adwaita). (8) roc's lld-link
  line says `/subsystem:console`. The host's `.drectve` directive `-subsystem:windows`
  (`host/src/lib.rs`) takes over, so a Windows app opens no console window, in a release and
  in `boink dev`. `host/src/console.rs` writes to the parent's console when output is not
  redirected, and starts child processes with no window.
- **Also found** (outside the platform, not changed): since ba7bdff the engine's `splitKey`
  (`hostlib/engine/engine.zig`) reads any key starting with `\x01` as an indexed key, but
  `packages/core/Lift.roc`'s culled-list keys (`"\u(1)gap N"`, `"\u(1)fill J"`) start with it
  too, so `ui m5/biglist` and `m5/biglist-focus` fail ("each keys: key "1" is at items 1 and
  16"); splitKey should require digits before the space, or Lift should use another prefix.

### Perf pass (2026-11-21)

Steps D1 and D2 of the scheduled performance pass (`docs/gpu/PERF-PASS.md`;
`docs/BOINK_SIGNALS.md` 8.1). D1: the resolve after a change should cost about as
much as the change, not the mounted document. D2: what is left for a large DOM that is not an
`each_window` list.

- **Where the cost was** [measured: `log-phase-times` and timers around Taffy's passes, 10,000
  flex rows, 50,000 nodes, release build]. Not in Stylo and not in Blitz's damage pipeline: the
  style traversal follows Stylo's dirty-descendant bits, `propagate_damage_flags`, the transform
  pass, the paint-tree build and the damage clearing already skip clean subtrees, and Taffy's
  layout cache hits at the root when nothing changed (5 µs). Two passes walked the whole tree on
  every resolve: **`taffy::round_layout`** (10 ms of the 11.6 ms with no change; it visits every
  box, and Blitz has no incremental version) and **`resolve_layout_children`** (1.8 ms; its
  "no construction damage" branch recursed into every child anyway). A change of one row added
  1 ms of Taffy's block algorithm over the list's 10,000 cached children. The host side needed
  nothing: the op applier writes through `DocumentMutator`, which already marks only the nodes
  an op touches.
- **Patches** (`platforms/blitz/patches/blitz`, notes in its README; upstream-first, none
  sent): **0015** `resolve-stats` (+46: `BaseDocument::resolve_stats()`, how many nodes the last
  resolve constructed, laid out and rounded; the host enables the feature for its tests),
  **0016** construction skips an element with no construction damage in its subtree's damage
  union (+13 −2), **0017** a Blitz `round_layout` (`layout/round.rs`) that skips a subtree whose
  root's layout did not change since its last rounding (`LayoutData::layout_changed`, set by a
  layout run in `PerformLayout`, by `set_unrounded_layout` with a new value and by
  `unrounded_layout_mut`) and whose parent did not move (`rounded_parent_pos`); visited boxes
  round exactly as Taffy's (+138 −3), **0018** also keeps the rounding of a subtree whose parent
  moved by whole pixels (+10 −3: a row of integral height inserted above).
- **Tests** (`platforms/blitz/host/src/perf.rs`, run with the host's unit tests).
  `resolve_visits_follow_the_change`: 10,000 rows in 100 groups (50,428 nodes); a resolve with no
  change constructs at most 2 nodes and lays out and rounds none; a change of one row's text,
  class or a row inserted visits at most 400 in each phase (measured: 210 construction visits,
  6 or 7 laid out, 6 or 7 rounded, 156 rounded for the insert). Without 0016 and 0017 the
  no-change resolve constructs 30,207 nodes and rounds 30,206 (fails); without 0017 it still
  rounds 30,206; without 0018 the insert rounds 15,105 (fails). `incremental_matches_fresh`: 4
  times 3 random runs (default; `BOINK_PERF_SEEDS` more; 180 runs passed once) of 40 bursts of
  text, class, `display: none`, `style`, insert, remove and move updates on lists, documents,
  tables and grouped lists, half with rows of a fractional height: after each resolve every
  element's box and every text equal those of a new document given the same ops in one batch,
  and every 8th step the painted pixels too. It fails with a broken skip (a variant of 0016
  that skipped the document node left inserted rows unlaid out at step 0).
- **Benchmark.** `tests/blitz/perf/run.sh` (`perf::tests::resolve_bench`: documents built with
  the op applier, median of 15 updates, 3 runs) and `tests/blitz/perf/biglist.sh` (`bench
  wheel` on `examples/biglist_l3`, 40 one-row wheel steps, 2 runs); `scripts/blitz.sh perf` runs
  both. Resolve per update, ms, median (the spread of the medians over the runs):

  | Case | Before | After |
  |---|---|---|
  | List 200 rows (1,023 nodes): none / text / class / style / insert | 0.05–0.07 / 0.10–0.14 / 0.11–0.16 / 0.10–0.14 / 0.12–0.17 | 0.000 / 0.04–0.06 / 0.04–0.07 / 0.03–0.06 / 0.05–0.09 |
  | List 2,000 (10,023 nodes) | 0.46–0.55 / 0.71–0.85 / 0.71–0.86 / 0.69–0.92 / 0.71–0.91 | 0.000 / 0.29–0.46 / 0.30–0.47 / 0.26–0.39 / 0.38–0.72 |
  | List 10,000 (50,023 nodes) | 10.6–11.8 / 12.8–13.9 / 12.9–14.5 / 14.0–16.2 / 13.0–16.1 | 0.000 / 1.9–2.2 / 1.9–2.2 / 1.8–2.1 / 4.1–6.4 |
  | Document 10,000 paragraphs (60,024 nodes) | 0.48–0.58 / 2.4–2.9 / 2.5–2.7 / 2.7–3.0 / 2.5–2.7 | 0.000 / 2.6–4.3 / 2.8–3.1 / 2.1–2.4 / 2.7–3.1 |
  | Table 10,000 rows of 3 cells (70,027 nodes) | 2.3–2.7 / 32–33 / 58–65 / 29–33 / 29–32 | 0.000 / 30–34 / 68–70 / 33–34 / 34–40 |
  | biglist culled, 100k rows (63 blocks), wheel step: resolve / paint | 0.28–0.39 / 0.84–1.06 | 0.27 / 0.83–0.98 |
  | biglist `plain` 10,000 rows mounted: resolve / paint | 17.4 / 18.7–19.1 | 0.16–0.21 / 1.3–1.7 |
  | biglist `plain` 1,000 rows: resolve / paint | 0.41–0.43 / 1.1 | 0.02 / 0.8 |

  (The machine was shared with another session's builds: the spreads are wide; the shape of the
  numbers is the result.) `paint` of the harness includes a resolve with no change, so the
  unculled paint fell from 19 ms to 1.5 ms with it. A no-change resolve is now O(1) at every
  size, and an unculled 10,000-row list scrolls with a cheaper resolve (0.16 ms: the status
  text) than the culled one (0.27 ms: it mounts and unmounts rows each step).
- **What is left of D1.** A change costs one pass over the children of each element on its path:
  Taffy's block, flex or grid algorithm over their cached layouts (about 100 ns per child), the
  style traversal's and the damage passes' child scans, construction (`CONSTRUCT_BOX` goes to
  every ancestor, so each collects its layout children again), the transform and paint-tree
  passes. About 2 ms for a change among 10,000 siblings, 0.3 ms among 2,000. Inserting into a
  list rounds again the following rows (their location changed) and, with a fractional row
  height, their subtrees (4–6 ms at 10,000 flat rows). Not patched (upstream design work; the
  patches README lists them): construction damage propagated to all ancestors (with inline
  content beside blocks an ancestor rebuilds its anonymous blocks and their inline layouts), a
  table cell's content change rebuilding and laying out the whole table (30 ms at 10,000 rows),
  the `writing-mode` build's full rounding pass.
- **What is left of D2.** After D1 an unchanged off-screen subtree costs nothing in a resolve
  (cache hit, no construction, no rounding); paint culls each child by its box but still visits
  every child of a visible container (1.3–1.7 ms for 10,000 rows). What still grows with the
  document: the mount (about 190 ms and all the memory for 10,000 rows: style, inline layout of
  every text, layout), the per-sibling passes above, tables, and the AccessKit tree, which
  `a11y.rs` builds whole each frame while an assistive technology listens. `each_window` stays
  the answer for long uniform lists.
- **E8 on the desktop** (the shared engine's bounded, hashed switch cache, ecdc97f). (a) The
  adapter (`platforms/blitz/engine/engine.zig`) gets `dropLowered`: a freed switch branch's Roc
  op list leaves `LOWERED` and is dropped at once, not at exit. No `opsGen`: the engine frees a
  branch in the call that unmounts it, which is safe because `emit` copies every string (the
  TEMPLATE HTML, hole, event and subscription names) into the op buffer's arena. (b) **A bug
  E8 exposed in the applier:** a freed template's id is used again for the next compile and
  sent again, but `blitzview` kept the parsed prototype of the first HTML under that id, so a
  clone made the old DOM and its ref paths failed (`blitz-a11y`'s widgets app died when its
  select closed). A TEMPLATE for a known id now drops the old prototype (`forget_proto`, unit
  test `template_id_sent_again`). (c) The engine's heap is counted (the adapter's allocator
  wraps glibc's malloc) and `boink_engine_stats` reports it with `LIVE_TMPLS`, `STAT_COMPILES`,
  `STAT_PROBES` and `N_UNUSED`; the harness gets `repeat N LINE...`, `mark NAME` and `expect
  delta NAME FIELD MIN MAX`. (d) `boink_engine_deinit` freed every template slot, also the freed
  ones (no template since E8), and leaked each switch entry's template list; it now calls the
  shared `freeAllTemplates()` (3a85019) and drops `LOWERED` itself. The harness line
  `exit-heap MAX` checks the engine's heap after deinit: 0 bytes in `perf/keys`. Apps with
  style holes keep 135–137 B: the shared engine's private `STYLE_BUF` (the joined `style`
  attribute) is never freed. (e) Test
  `tests/blitz/perf/keys.scm` on `examples/blitz/switch_keys_l3/switch_keys.roc` (a copy of
  `examples/keys_l3/app.roc`): after a warm-up of 300 keys, 3000 new keys leave the live templates at
  20, the live Roc allocations at 31 and the engine's heap at 14,631 B (+36 B); a shift of 2000
  rows each with a switch on its value compiles 1 branch and looks at 3,593 entries (1.8 per
  lookup). Without `dropLowered` the Roc allocations grow by 3,000 and the engine's heap by
  182 KB (the test fails). (f) `blitz-a11y` then failed on widgets in most runs with "The application no longer
  exists" while the app was alive: the walk after pressing option Apple raced the update that
  removes the list box (a child counted, then gone). `check.py`'s `nodes_of` walks again on such
  an error (at most 10 times, each retry printed); one retry has always been enough.
- **Deviations.** (1) The benchmark is a Rust unit test that drives the op applier with the ops
  the engine emits (exact and fast to iterate), not a Roc app; the real engine's numbers come
  from the biglist `bench wheel` scripts. (2) No host change: the brief expected the applier to
  mark the changed nodes, which `DocumentMutator` already does. (3) The counter test needs a
  test-support patch (0015) in the series. (4) 0018 is exact only up to f32 rounding: a shifted
  sum may differ from a fresh one by ulps, which changes a rounded edge only within an ulp of a
  half pixel; it is a separate patch so that it can be dropped alone. (5) **D2: no
  content-visibility skip.** After D1 off-screen subtrees no longer cost in the resolve, so a
  skip would help the mount only, and it needs size estimates (`contain-intrinsic-size`) and
  invalidation that Blitz does not have: a larger upstream feature. Measured row heights for
  `each_window` are not done either: they change the shared engine's `Lift` code (not desktop
  files). (6) **D4 not done**, recorded as accepted: a `style` attribute write costs what a class
  change costs (1.8–2.1 ms against 1.9–2.2 ms at 10,000 rows; 0.03–0.06 ms at 200), the
  restyle and relayout of the element's path, not Stylo's parse of the short declaration block;
  one op per property needs the shared engine to say which style hole changed (`writeStyle`
  gets the joined string).

### Next phase and the queue of next work (2026-11-22, design only)

`docs/BOINK_WRITES.md` ("a write says what it touched") is the design of the next phase
of the shared engine and of `Lift`, `Html` and boink. Nothing of it is built or measured. It
covers steps 3 to 5 of `docs/gpu/PERF-PASS.md` (E3, E2 and the cheap engine rows); the desktop
rows D3 to D6 stay in the perf pass.

**The queue of next work is one list: "Work queue" at the top of `docs/BOINK_WRITES.md`.**
Take it in that order:

1. W0, the probe (WRITES section 7).
2. Allocation counters in the check host and a committed limit for each measured update
   (`docs/TEMPLATES_DESIGN.md` 12.3). It is a gate of all later steps.
3. W1 to W6 (WRITES section 7).
4. Dev mode, `boink dev`, steps D1 to D4 (`docs/TEMPLATES_DESIGN.md` 12.1). D3 is this host: reload
   after a build, and a template markup edit without a build, the window kept in place.
5. The language server and grammar, steps L1 to L3 (`docs/TEMPLATES_DESIGN.md` 12.2).

What the queue means for this host:

- **Read and write sets on the desktop.** Only the web host is built with the sets of boink M4
  today (`build.zig:85-96`). Step W1 adds the option to the desktop engine build, so that a hole
  whose labels miss the write is not called.
- **Label scopes.** Op 7 gets `n` 1 (a label scope) and `n` 2 (a label table). Until the
  desktop host has sets it must treat `n` 1 as a plain scope, not as a keyed scope (op 7 `n`
  0, what `focus_keyed` made until W6 removed it; WRITES 3.1).
- **Edit reports.** A handler that edits a list reports the edit through `Ctx.say!` kind 9
  while it runs (WRITES 3.4). The desktop host passes that kind to the engine before the
  refresh of the write (step W5). A host that drops it stays correct and does a shape refresh.
- **Gates.** Since C3 (docs/BOINK_CONSOLIDATE.md) the desktop builds the engine without
  gates (`BOINK_ENGINE_GATES=1` in `host/build.rs` builds it with them): `Html` has no gated
  form (`each_eq`, `focus_eq`, `memo` and `each_policy` left it in C3). (`each_eq` as the default
  of the lists is DVUI's: `Dvui.each` is `Lift.each_eq_computed`.) The `each_with`
  fingerprint is gone too (C2). Q11 measured the
  desktop with gates off and `each_eq` against `each` with labels and reports (E3): see
  "Q11 and the Ui labels" below.
- **Not covered.** D4 (one op for each style property) needs the engine to say which style
  hole changed; the write labels do not give that. Large computed lists and `each_window` keep
  their keys call.

### Sets and dev mode (2026-11-22)

The desktop part of the first two items the queue gives this host: the read and write sets
of boink M4 in the desktop engine (the desktop half of W1's "sets option in the desktop and dvui
hosts"; labels and the label table are W1's, not done here), and dev mode level 1 (D3, level
1 only: reload after a build with the windows kept in place, and the error overlay).

- **Sets in the engine: always on.** The adapter (`engine/engine.zig`) declares `sets` from
  an options module that `host/build.rs` writes (`BOINK_ENGINE_SETS=0` builds without). Cost,
  measured: the engine object's text +616 bytes, data +8 (zig `ReleaseSafe`, x86_64); a linked
  app +576 bytes of text (TodoMVC template, 28,434,869 -> 28,435,445). Time: no difference
  above noise (300 todos, 400 toggles and 200 key presses on the plain platform: 2.27-2.44 s
  without, 2.23-2.36 s with, three runs each). An op list from `Template.lower` has "" (all)
  in every `b`, so an L3 app calls exactly the holes it called before. A flavor would mean a
  second `libhost.a` (200 MB, a host build) for 600 bytes, so there is none: the web keeps two
  hosts because 1,458 bytes count in a wasm download; here they do not.
- **The `ops` flavor.** `scripts/blitz.sh` makes `platforms/blitz/ops.roc` from
  `main.roc` (gitignored; made again when it differs): the platform requires `ops` next to
  `view` and lowers `ops(ctx_for)` in place of `Template.lower_checked(view, ctx_for)`. The
  render law (`View.render(view)`) and the debug check stay, so the one flavor is the web's
  `ops` (check) and `release-ops` at once (the desktop's check is a run-time flag).
  `build_app` (and `scripts/blitz.sh build APP.roc`, new) builds an app whose header exposes
  `ops` with `--replace-dep ./platforms/blitz/main.roc ./platforms/blitz/ops.roc`, and an
  app in a directory with `.boink` files with boink (`$BOINK`, else `zig-out/bin/boink`, else
  built from `zig/boink` into `.tmp/blitz/boink`); `BOINK_FLAVOR=view` builds the plain platform
  (binary `NAME-view`). `scripts/roc-build-app.sh` is not used or changed.
- **The debug check.** The shared engine already verifies an update that skipped a hole by
  its sets and reports a stale cell as `read set: ...`; the desktop runs it with
  `--boink-check` (every harness script). **Changed:** a broken promise the check reports now
  fails a harness script (`FAIL check: ...`; it was printed as `  check: ...` and the exit
  status ignored it). No committed expected output had such a line.
- **Example and test.** `examples/blitz/todomvc/` (`app.roc` and a copy of
  `examples/todomvc/TodoMvc.boink`); `scripts/blitz.sh sets` (in `test`) runs
  `tests/blitz/sets/todomvc.txt` (3 todos at the start; add, toggle, the three filters,
  edit by double click and typing, clear completed, toggle all twice, remove) on both flavors
  under the check with `BOINK_UI_TRACE` (new: the canonical DOM and the hole calls after each
  line). The DOM is the same after each of the 32 lines; **hole and keys calls: 743 without
  the sets, 540 with (-27%)**; the web measured 229 -> 172 (-25%) on its 12 TodoMVC steps.
  Most of the gain is typing (56 -> 84 calls for four letters in the new todo field without,
  320 -> 240 for ten in an edit field) and the filters (27 -> 6). `expect delta NAME calls MIN
  MAX` reads the same counter (`boink_engine_stats` has 7 fields now: hole calls since the start,
  and whether the engine reads sets).
- **Mutant.** `tests/blitz/sets/mutant.roc` maps the generated op list so that every hole,
  show flag and switch key (branches too) claims to read only field 0 (`todos`); built next to
  a copy of the template, it fails the same script with `broken promise: read set: after the
  "input" handler, whose write set the template states, a hole changed from "" to "m"`.
- **Op 7 with `n` 1 (a label scope, WRITES 3.1).** The shared engine ignores `n` of op 7:
  `compile.zig` makes every op 7 a `SLOT_KEYED` slot (an anchor and a `.keyed` block whose key
  is `a`), so a label scope is a keyed scope (then `focus_keyed`'s, removed in W6) today, and a write in scope `settings`
  skips its sibling scope `settings.theme`. `tests/blitz/sets/labels.roc` (op list by hand:
  a button in `settings`, a hole in `settings.theme`) shows it: the hole stays at "0" and the
  check reports `focus_keyed: a write in scope "settings" skipped scope "settings.theme"`.
  `scripts/blitz.sh sets` reports this probe and does not fail on it; it passes once
  `compile.zig` treats op 7 with `n` other than 0 as a plain scope (W1; a shared file).
  Since C1 `SLOT_KEYED` and the `.keyed` block are gone: op 7 with `n` 0 is a plain scope too.
- **Dev mode level 1** (`host/src/dev.rs`). Off unless `BOINK_DEV_STATE` is set. Interface
  (agreed with the boink session, built as below):

  | Part | As built |
  |---|---|
  | Start | `main` calls `dev::init()` before the window (or the headless harness) starts: it reads `$BOINK_DEV_STATE` and installs the SIGTERM handler (`--boink-run`, `--script` and `--boink-script` keep SIGTERM's default). A missing or unreadable file is a fresh start. stderr: `[host] dev: state FILE (N windows), errors from DIR/dev-error` |
  | State file | Plain text, one record per line, `key value...`; unknown keys, comments (`#`) and bad records are skipped. Written: `window KEY X Y W H [maximized]`: KEY the `id` of the window's `boink-window` element (else `main` for the main window, `window<K>` for another); X, Y the outer position in logical px, or `-` where the OS gives none (Wayland); W, H the content size in logical px. Written atomically (a `.tmp` file renamed over it) |
  | Restore | When a window opens: its size (and position, maximized) from the record of its key; the element's attributes still apply when they change later. Headless: the document's size |
  | SIGTERM | The handler sets a flag and pokes the host's wakeup (an eventfd, async-signal-safe); the `boink-dev` thread wakes the winit loop; the turn writes the state and exits 0 through the normal shutdown (tasks end, the engine frees everything). No Roc runs on the signal. stderr: `[host] dev: wrote FILE (N windows)` |
  | Errors | `DIR/dev-error`, where DIR is the directory of `$BOINK_DEV_STATE`. The thread polls its stamp (mtime, inode, length) every 200 ms. Text (trailing whitespace dropped) is shown over every window, also ones opened later; empty, blank or missing removes the overlay. stderr: `[host] dev: error overlay shown (N lines)` / `removed` |
  | Windows | No SIGTERM there (boink ends the process); the overlay works |

  The **overlay** is an element the host inserts after `<body>` in each window's document
  (`<div id="boink-dev-error" role="alert">` with a title line and a `<pre>`, inline style,
  `position: fixed` over the whole window, opaque). The engine writes only under `<body>`
  and the render law and `canon` read `<body>`, so the app's DOM and its ops do not see it;
  it is in the AccessKit tree (a screen reader reads the error). It takes the pointer: the
  last good build stays running under it but cannot be clicked until the error is fixed.
- **Dev mode tests** (`scripts/blitz.sh dev`, in `test`; `tests/blitz/dev/`): the state
  round trip on the windows example (`state-save.txt` resizes both windows and writes the file
  with the harness line `dev save`; `state-load.txt` finds them at 500x400 and 350x260, and
  fails without the file); SIGTERM during a `wait 60000` (exit 0 in under a second, the file
  written through the normal shutdown); the overlay (`dev error "..."` writes the file as a
  failed build does: shown in both windows, the law holds, a second error replaces it, `""`
  removes it, the app takes typing again). Unit tests: `dev::tests` (format and parse),
  `blitzview::tests::dev_overlay` (every window, one opened later, the canon unchanged).
  `tests/blitz/dev/run.sh` imitates `boink dev`'s loop (build; a failed build writes the report
  without colours to `dev-error` and the old app keeps running; a good build empties it,
  SIGTERM, 5 s, SIGKILL, starts a copy of the new executable with `BOINK_DEV_STATE`; polls the
  app directory every 0.5 s; limits on builds and seconds). `--selftest` runs it on a copy of
  the windows example: a syntax error is shown in the running app, the fix restarts it with
  exit 0 and the windows at their sizes. Headless in `test`; `--window` in real windows is the
  new CI step `blitz-dev-window` (`scripts/blitz.sh dev --window`): a state file asks for
  520x380 and 330x210, the OS windows open at those sizes and the next build gets them back
  (Wayland: positions `-`; X11, checked once by hand with `WAYLAND_DISPLAY` unset: the
  positions are written and restored).
- **Deviations.** (1) Sets always on, not a flavor (above). (2) The `ops` flavor is made by
  `scripts/blitz.sh`, as the brief asked, not by `roc-build-app.sh`; the release SDK
  (`scripts/package-blitz.sh`) does not ship `ops.roc` yet, so an SDK user builds template
  apps with `view`. (3) A broken promise fails a harness script now. (4) The overlay is an
  element in each document, not a layer drawn by the host: it needs no text layout of our
  own and is in the accessibility tree; it blocks the pointer. (5) The state is written on
  SIGTERM only, not when the user closes the app. (6) No scroll or focus keys yet (optional
  in the interface). (7) The headless harness has no window positions, so its records have
  `-`. (8) The test loop polls with GNU `ls --time-style` (Linux).

### Allocation gate, patch tests, SDK ops flavor, dev quit file (2026-11-22)

Four follow-ups: the allocation gate of the queue (item 2, `docs/TEMPLATES_DESIGN.md` 12.3) on
the desktop, tests for the patches that had none (Blitz 0004, 0009's Space path, anyrender
0001), the `ops` flavor in the release SDK, and a quit fallback for dev mode on Windows.

- **Allocation gate.** The desktop's Roc allocator is the Rust host's (`roc.rs`
  `roc_alloc`, `roc_realloc`; the engine's Roc strings go through the same functions via
  `RocHost`), not `hostlib/alloc.zig`. It now counts `ALLOC_CALLS` (each allocation and
  each reallocation) and `ALLOC_BYTES` (the bytes they ask for). Unlike the web, a
  reallocation counts whether it moves or not: glibc's `realloc` moves depending on the
  heap's layout, which changes with the environment (a first version that counted only
  moves gave the plain TodoMVC add 9 calls in the tree and 10 in the SDK smoke, from
  another directory). Counting requests, the counts are equal across environments (checked:
  the same `[alloc]` lines from `/` with a 3,000-byte extra environment variable).
  The engine adapter reads them through `boink_host_roc_allocs` at the start of an update
  (`runAct`, after the event's Roc string is made; `boink_engine_write_compute`, the task
  write box on its fiber; `boink_engine_defer_apply`) and at `refreshed`, before the debug
  check (which calls holes again), and reports the last update's calls and bytes and the
  number of updates measured in `boink_engine_stats` (10 fields now). The harness line
  `allocs NAME` compares the last update of the step before with the line
  `[FLAVOR/]SCRIPT.NAME CALLS BYTES` of `tests/blitz/alloc_limits.txt` (the nearest
  `alloc_limits.txt` above the script, or `BOINK_ALLOC_LIMITS`; FLAVOR from `BOINK_ALLOC_TAG`,
  which `scripts/blitz.sh sets` sets to `ops` or `view`). Over a limit fails, so does a
  missing line or a step that made no update; `ALLOC_RECORD=1` prints `alloc-limit` lines
  instead (`ALLOC_RECORD=1 scripts/blitz.sh allocs` runs the scripts and prints them all).
  The values always go to stderr (`[alloc]`), so the expected outputs stay as they were but
  for the `> allocs NAME` lines.
- **Limits as committed** (exact counts, as the web's; reruns gave the same):

  | Scenario | Calls | Bytes |
  |---|---|---|
  | `m3/todos` (todos, L3): add a third todo / toggle / remove | 6 / 6 / 5 | 456 / 568 / 416 |
  | `m5/biglist` (100,000 rows): scroll 5 rows / 1 row | 12 / 10 | 6,401,156 / 6,401,148 |
  | `perf/keys`: a new key / mount 2,000 rows / shift them | 8 / 14,003 / 2,008 | 1,232 / 1,824,072 / 80,920 |
  | `sets/todomvc`, ops flavor: add / toggle / filter / edit key / clear / toggle all / destroy | 10 / 9 / 8 / 9 / 3 / 11 / 3 | 1,336 / 1,408 / 1,224 / 1,408 / 272 / 1,024 / 176 |
  | `sets/todomvc`, plain flavor: the same steps | 10 / 12 / 16 / 12 / 6 / 14 / 6 | 1,336 / 1,528 / 1,544 / 1,528 / 392 / 1,144 / 296 |

  What they show: the template with the read sets allocates less than the plain platform in
  every step but the add (equal; the filter: 8 calls against 16), the TodoMVC numbers are of
  the web's order (L3 add 5 / 224 there, 6 / 456 here with another app). **Finding:** a biglist
  scroll asks for 6.4 MB: the app's `status` hole (`examples/biglist_l3/BigList.roc`) computes
  `m.rows.keep_if(|r| r.done).len()`, which copies the 100,000 rows (64 bytes each) on every
  refresh that calls it; a count that does not build a list would not. Not changed here
  (`examples/biglist_l3` is shared with the web); the limit keeps it from growing.
- **Mutant.** `scripts/blitz.sh allocs` (in `test`) builds a copy of `examples/blitz/
  todos.roc` whose `left` is `m.todos.map(|t| t).keep_if(...)` (one more list copy where
  `left` is called) and runs `m3/todos` on it: it fails on its limits alone
  (`allocs add: 8 allocation calls, 824 bytes; the limit of m3/todos.add is 6 calls, 456
  bytes`), and no other line fails.
- **0004 (placeholders).** New expectation `expect ink SEL MIN [MAX]`: the pixels of the
  element's content box (border box less border and padding, painted with vello_cpu) that
  differ by more than 32 from the box's most common colour. `m3/placeholder` checks
  `#name` >= 120, `#email` >= 240, `#notes` >= 80 while empty and `#email` >= 240 after its
  text is deleted (measured 250, 495, 168, 520 with the patch; half, so that a caret, about
  20-32 pixels, does not pass).
- **0009 (Space).** The harness gets `keydown SPEC` and `keyup SPEC` (one event each) and
  the key name `Space`. `tests/blitz/m5/space.scm` (in `ui`, on `m3/forms.roc`): Space on
  a button (`#inc`; `#inner`, whose click bubbles to its card), on a checkbox (`#agree`, its
  `change` fires) and on a radio button reached with Tab (`#green`); Ctrl+Space activates
  none of them; a keydown on the checkbox and its keyup on the next button activate neither.
- **Remove-the-patch check** (one build with 0004 and 0009 both left out of `series`, then
  `series` restored and the host rebuilt; the two tests touch disjoint code): the four `ink`
  lines of `m3/placeholder` fail (0, 0, 0 and 32 pixels: the caret) while its pixel golden
  `placeholder-empty.png` still passes (5 per mille of 480x400 is 960 pixels, the
  placeholders are 913: the README's suspicion confirmed); `m5/space` fails 10 lines (Space
  does nothing; Ctrl+Space and the moved focus look the same then, so they guard the other
  side).
- **anyrender 0001 (one device).** New anyrender patch **0002** (+27 −9): process-wide
  counters of the wgpu devices and vello renderers that window renderers make,
  `anyrender_vello::window_gpu_counts()`; `VelloSharedContext::device_count` (0001) cannot
  see the unshared path. The host prints `gpu: N devices, M vello renderers for K windows`
  when `--boink-exit-after` ends it; `scripts/blitz.sh windows` (CI `blitz-windows`)
  requires 1 and 1 for its three windows, then runs again with `BOINK_SHARED_GPU=0` and
  requires 3 and 3 (measured on Wayland: exactly that).
- **The SDK ships the ops flavor.** `scripts/package-blitz.sh sdk` adds
  `platforms/blitz/ops.roc` (made by the new `scripts/blitz.sh ops`, the same
  `ops_flavor` as `build`), `bin/boink` (zig/boink built static for the x86_64 baseline CPU,
  ReleaseSafe, stripped;
  1.2 MB) and `bin/boink-build APP.roc [roc build options]`
  (`platforms/blitz/sdk/boink-build`, POSIX sh with builtins only, so PATH needs roc alone):
  boink for a directory with `.boink` files, `--replace-dep <sdk>/platforms/blitz/main.roc
  <sdk>/platforms/blitz/ops.roc` for an app that exposes `ops` (`BOINK_FLAVOR=view` for the
  plain platform), else `roc build`; absolute paths work for `--replace-dep` (checked: the
  build calls 540 holes on the sets script, the ops flavor's count). The SDK also has
  `examples/blitz/todomvc`, and its README says how to build a template app. `smoke`
  builds it from the unpacked SDK with roc alone on PATH in both flavors and runs the sets
  script under the debug check on each (with the allocation limits): both pass, 540 hole
  calls with the ops flavor and 743 without (the numbers of `scripts/blitz.sh sets`). Also
  fixed in passing: the SDK's THIRD_PARTY_LICENSES.md had an empty crate table (`cargo
  metadata --offline` failed on crates of other platforms, `accesskit_ios`, and the error
  went to /dev/null); it now runs with `--filter-platform x86_64-unknown-linux-gnu` (439
  rows). `boink_bin` in `scripts/blitz.sh` passed `--global-cache-dir` to `zig build`, which
  Zig 0.17 does not take; it sets `ZIG_GLOBAL_CACHE_DIR` now (the SDK's boink build found it).
- **Dev mode quit file.** For Windows, which has no SIGTERM: when `dev-state.quit` (the
  state file's name plus `.quit`) appears next to the state file, the host does what SIGTERM
  does: the loop's turn writes the state, the app ends through the normal shutdown with exit
  0. The `boink-dev` thread checks for the file at each poll of `dev-error` (200 ms). After the
  state is written the host deletes the file, so its disappearance tells `boink dev` that the
  state is on disk (the exit follows); a quit file present at start is stale and deleted. It
  works on every OS. The interface table of "Sets and dev mode" gets one row:

  | Part | As built |
  |---|---|
  | Quit file | `<state>.quit` (`dev-state.quit`) appears: as SIGTERM (state written, exit 0), detected within 200 ms; the host deletes it after writing the state; a stale one at start is deleted. stderr: `[host] dev: FILE appeared: quitting as on SIGTERM`, `[host] dev: removed FILE`. On Windows `boink dev` creates the file, waits for the process (5 s), then kills it |

  Tests: `scripts/blitz.sh dev` (headless): a stale quit file is removed at start, a new
  one during `wait 60000` ends the script (`> quit file: dev state written`, exit 0 in about
  1 s, the state written, the file gone). `tests/blitz/dev/run.sh` has `--quit-file` (a
  restart ends the app with the file; the loop's end still sends SIGTERM); `--selftest
  --window` (CI `blitz-dev-window`) uses it, so a real window takes the quit file on the
  restart and SIGTERM at the end.
- **CI** (`scripts/ci.sh`, `CI_TIMEOUT=900`): all 23 steps passed. pins 0 s, test 100 s,
  e2e-web 481 s, release 1 s, dvui-check 65 s, dvui-smoke 56 s, dvui-test-fiber 1 s,
  dvui-test-net 13 s, dvui-test-engine 67 s, dvui-test-sched 112 s, dvui-test-real 119 s,
  dvui-hello 0 s, dvui-test-walk 176 s, dvui-test 103 s, dvui-test-window 106 s,
  dvui-release-smoke 91 s, blitz-test 211 s (ui 43 of 43, sets, the allocs mutant, dev),
  blitz-window 6 s, blitz-windows 6 s (1 device; 3 with `BOINK_SHARED_GPU=0`),
  blitz-dev-window 8 s (the restart on the quit file), blitz-a11y 17 s, blitz-cross
  97 s (4 targets), blitz-release-smoke 121 s.
- **Deviations.** (1) Limits are recorded on a tree that holds the boink session's
  uncommitted W1 edits to `hostlib/engine` (the desktop engine builds the shared engine from
  the working tree); W1 changes which holes an update calls, so its commit may need new
  ops-flavor limits (a limit changes only in a commit that says why). The label scope probe
  of `sets` passes on that tree ("op 7 n 1 acts as a plain scope"). (2a) A reallocation counts whether it moves or not (above), unlike the web's counter.
  (2) A limits file with a
  harness line (`allocs NAME`), not inline `expect allocs <= N`: one file, as the web's, and
  the sets script runs on two flavors with different counts. (3) "The last update" of a step
  (as the web's), not the sum of the step's updates; a step whose input fires two handlers is
  measured on the second. (4) One build with 0004 and 0009 removed together, not one each.
  (5) The device count needs a patch of its own (anyrender 0002, test support). (6) The SDK
  gets a prebuilt `boink` and a shell script next to `roc`; the "roc alone" rule now means roc
  and the SDK's own bin/. `bin/boink` is built from the working tree's `zig/boink` (the boink
  session's uncommitted `gen.zig` edits included). (7) The quit file is checked by polling,
  not with a file watcher, as `dev-error` is.

### W2: label scopes, write labels and reply labels on the desktop (2026-11-22)

WRITES W2 (`docs/BOINK_WRITES.md` 3.1, 3.5, 7; boink commit 412db89) on the desktop:
`Html.scope(labels, view)` and `.writes(labels)` from L3, and replies and task writes that
keep the labels of their handler's scope. The desktop's plain platform lowers the view with
`Template.lower_checked`, which keeps the scopes (op 7, `n` 0, key byte 1 then the labels)
and the labels after the event, and the desktop engine is built with the sets, so an L3 app
gets its labels with no `ops` flavor.

- **The event alone.** `Native.on` gives the ON op `hd.name` (the event without its write
  labels), and `runAct` gives `ACT.event` the same, so the DOM gets `click`, not
  `click status`, and a task the handler starts is named `[on click]`.
- **Reply labels.** `boink_engine_act_writes()` (a read entry): while a handler's acts run,
  its `Handler.reply` (the labels of the label scope around it, as path bits); ALL for a
  subscription, outside an act, or without sets. `tasks.rs` keeps it in each task's `Info`
  (`writes`) at `Host.start!`; a task started or spawned by a task inherits its starter's;
  a task node, a task at init and a write with no task and no act get ALL. Every reply
  effect is a task on the desktop (`main.roc` `send_effect!`), so the three write paths
  cover them all: a write on a fiber (`boink_engine_write_commit(bh, out, writes)`), an R8
  `defer!` (`run_defer`, the task still there: it ends only after its body scope closed) and
  a main-stack write (`do_write`; a handler's queued `access!` keeps the act's set from when
  it was queued) both through `boink_engine_defer_apply(bh, f, writes)`. The engine sets
  `E.DEPS = writeMask(writes)` before `refreshAll`, which puts it back to ALL.
- **One difference from the web host.** The web keeps the read bits (`Reply.deps =
  E.ACT_DEPS`); the desktop keeps the write set and makes the bits at the write
  (`writeMask`), as a handler does (WRITES 3.1, "Late templates"): a switch branch compiled
  between the handler and its reply can bring a read path under the scope, and kept bits
  would miss it. The paths are interned for the whole run, so the set stays valid.
- **The "all" report.** `boink_engine_stats` has 14 fields: the last four are
  `E.allReport()` (holes, holes that read all, handlers and subscriptions, those that write
  all). The harness line `labels` prints them.
- **Test** (`scripts/blitz.sh scopes`, also the end of `sets`, so in `test`):
  `tests/blitz/sets/scopes.roc`, an L3 view with seven scopes (`draft`, `items` twice,
  `count`, `status loads`, `loads`, `busy status`), handlers with `.writes`, a Load button
  whose `ctx.after!` reply writes `status` and `loads` (a task write on its fiber), a Run
  button whose `ctx.run!` task writes on its fiber and has a `defer!`, and one hole outside
  every scope; script `tests/blitz/sets/scopes.txt` under `--boink-check`. The same view
  without labels is made from the file (the bodies of `scope` and `writes` replaced). Gates:
  both runs pass with no broken promise; the same DOM after each step; fewer hole calls with
  labels, in all and in the `until` steps (where the replies and task writes land); the task
  of the Load handler is `t1 start [on click]` (`BOINK_TRACE`); the mutant whose Load scope is
  `status` (its reply also writes `loads`, read in scope `loads`) fails with `broken
  promise: read set: after the "task write" handler ... a hole changed from "0" to "1"`.
  Measured (29 steps): 304 hole calls without labels, 112 with them (-63 %);
  in the `until` steps 60 -> 17 (the Load reply 12 -> 4, the Run task's two writes and its
  defer 36 -> 9, the second reply 12 -> 4); the report at mount and at the end: holes 9,
  reading all 1 (the summary), handlers and subscriptions 6, writing all 0.
- **Revert checks** (each once, then restored, the host rebuilt): line 250 back to
  `.event.asSlice()`: the clicks on `.writes` handlers never arrive (`#list` stays empty,
  the DOM differs, the scopes run fails); line 431 back: `FAIL sets: the task of the Load
  handler is not named by its event alone: t1 start [on click status]`; tasks keep ALL (the
  state before this entry): `hole calls ... replies and task writes 60 are not below ...
  60`, and the mutant is not caught; tasks keep 0 (a set too narrow): the debug check
  fails the labelled run and the DOM differs (`#loads` stays `0`).
- **todomvc and the limits.** The sets script still gives 743 hole calls without sets
  and 540 with them (boink writes a label table, not scopes, so its handlers' replies keep
  ALL). Every allocation limit of `tests/blitz/alloc_limits.txt` measures exactly as
  committed (m3/todos, m5/biglist, perf/keys and both sets flavors): nothing re-recorded.
- **CI** (`scripts/ci.sh --only ...`, `CI_TIMEOUT=900`): the seven desktop steps
  passed: blitz-test 233 s (cargo tests, ui 43 of 43, sets with scopes, the allocs mutant,
  dev), blitz-window 6 s, blitz-windows 6 s, blitz-dev-window 8 s, blitz-a11y 17 s,
  blitz-cross 53 s (4 targets), blitz-release-smoke 131 s. The web and dvui steps were not
  run here.
- **Deviations.** (1) Reply sets are kept as write sets and masked at the write (above), not
  as bits. (2) The test is in `tests/blitz/sets/`, not `examples/blitz/`, and its
  unlabelled twin is made by `sed` from it, so the two cannot drift. (3) The 431 gate reads
  the task trace (`BOINK_TRACE=1`, stderr) in `scripts/blitz.sh`, not a harness line: the
  event of `ACT` is seen only in the task's path. (4) The mutant of item 2 that the suite
  keeps is an app whose scope says less than its reply writes (as the web's stress mutant);
  the host mutants (ALL, 0) were run once, above.

### Desktop work queue (2026-11-23)

The desktop items that are not steps of the shared queue (`docs/BOINK_WRITES.md`, "Work
queue"). They come from the gaps recorded in the milestone notes above. The desktop session works
them in this order, in parallel with the shared queue; the desktop parts of the shared steps (W5
edit reports, W6 gates, dev mode D3 and D4) come first whenever their shared step lands. Each item:
a test that fails before the fix, the desktop CI steps green, and a note here.

**Patch rule** (the user, 2026-11-23): Blitz (and the other carried crates) are patched only for actual bugs and missing features against the specs, never to adjust a choice of Blitz's own to our preference; where browsers differ, Blitz's choice stands. Each item below is checked against this rule before work starts. Patches made before the rule stay.

| # | Item | Why | Source |
|---|---|---|---|
| Q0 | A template part cloned into an `svg` (an `each` item, a `switch` branch, any part whose parent is SVG) is parsed on its own in HTML context, so its elements get the HTML namespace and Blitz draws nothing (`{#each}` of `<path>` inside `<svg>`: all paths in the DOM, 0 pixels). The web runtime already parses each part in the namespace of the element it is cloned into (`runtime.js` `childNs`, one fragment per namespace); the desktop applier must do the same, `foreignObject` back to HTML included | A bug in our host, seen by an app (feldera-agentic-client's fnb works around it with one `svg` per item) | report from the feldera-agentic-client session, 2026-11-23, repro at boink 0.11.0 / 079c8d8. **Done** (2026-11-23, no patch): the applier parses each part in the namespace of its insertion parent's children, once per (template, namespace); `tests/blitz/queue/svg.scm` (L3) and `svg_tpl.txt` (the repro as a template); see "Q0, D4c-1 and Q3e" below. **The app (feldera-agentic-client's fnb) can drop its one-`svg`-per-item workaround** |
| Q8 | The animation clock never moves: `BlitzView::resolve` passes time 0, so CSS transitions and `@keyframes` (any Tailwind `transition-*`) never progress, while `is_animating()` keeps the window redrawing. Then animation steps A1-A3 of `docs/ANIMATION_DESIGN.md` (reduced motion, `@starting-style`, transition and animation events) | A bug in our host seen by every app with a transition | `docs/ANIMATION_DESIGN.md` (probe), 2026-11-23. **Done** (2026-11-23): A0 the host clock (`anim.rs`; the harness's virtual clock, `advance`, `expect animating`); A1 `prefers-reduced-motion` (Stylo 0002, a new carried `stylo_atoms` 0001, Blitz 0035; the portal's `reduced-motion`, else GNOME's `enable-animations`; harness `motion`); A2 `@starting-style` (Stylo 0003, Blitz 0036; Tailwind v4 `starting:`); A3 the eight transition and animation events and `get_animations` (Blitz 0037; app handlers through the router, nothing shared); `tests/blitz/queue/anim_*.txt`, the window's animation check, `tests/blitz/theme` (4 motion cases); see "Q8: the animation clock, reduced motion, `@starting-style`, animation events" below |
| Q1 | Hit testing of fixed boxes as in browsers: a fixed box inside a z-indexed fixed layer, and a transformed fixed box (`translate(-50%, -50%)`) | One render law: the same CSS must behave the same on web and desktop. `packages/ui` only avoids these shapes today | M5 notes; patches README "Not patched". **Done** (2026-11-23): Blitz patches 0019–0021, `tests/blitz/queue/fixed.scm`; see "Q1 and Q2" below |
| Q2 | No `click` on disabled controls in Blitz itself (browsers dispatch none) | The router drops them today; behaviour belongs in the DOM layer, as for the other events of the patch series | patches README "Not patched". **Done** (2026-11-23): Blitz patch 0022, the router's workaround removed, `tests/blitz/queue/disabled.scm`; see "Q1 and Q2" below |
| Q2a | `packages/ui` drops its two fixed-box workarounds: the dialog's backdrop and box become one fixed z-indexed layer, and the dialog centres with `transform: translate(-50%, -50%)` for any width | They existed only for the Blitz bugs Q1 fixed; the same component CSS then reads as in a browser, on web and desktop | "Q1 and Q2" below. **Done** (2026-11-23): `ui.css`, the dialog goldens; see "Q2a, Q2d and Q3" below |
| Q2b | Clips of an out-of-flow box: a browser clips it only by the clips on its containing-block chain; since 0019 the clips of the stacking context that paints it apply (a fixed backdrop inside a small `overflow: hidden` layer is cut to the layer). Needs per-item clip chains in blitz-paint | One render law | "Q1 and Q2" below; patches README "Not patched". **Done** (2026-11-23): Blitz patches 0025 (painting) and 0026 (hit testing), `tests/blitz/queue/clips.scm`; see "Q2b and Q2c" below |
| Q2c | An opacity group is clipped to its border box (an upstream TODO), so an adopted box outside it is not painted | One render law | "Q1 and Q2" below. **Done** (2026-11-23): Blitz patch 0027, the pixel goldens of `queue/clips`; see "Q2b and Q2c" below |
| Q2e | Opacity, clip-path and mask do not apply to a box's own outline and outer box shadow (Blitz draws them first): an `opacity: 0.5` card's shadow paints at full strength | One render law; shadows and outlines are common in `packages/ui` and Tailwind | "Q2b and Q2c" notes (a). **Done** (2026-11-23, patch rule: a bug, CSS Color 4 `opacity` and CSS Masking 1 apply to all the element paints, its outline included): Blitz patch 0028, `tests/blitz/queue/effects.scm` (pixel golden); see "Q2e to Q3c" below |
| Q2f | `body { overflow }` is not propagated to the viewport (CSS Overflow 3); such a body also clips the z-indexed boxes inside it | One render law; no app here sets it yet | "Q2b and Q2c" notes (b). **Done** (2026-11-23, patch rule: missing feature, CSS Overflow 3 §3.1.4 "UAs must apply"): Blitz patch 0029, `tests/blitz/queue/body.scm`; see "Q2e to Q3c" below |
| Q2g | The `clip` property and `clip-path` clip fixed descendants (as effects); check against the spec; patch only if Blitz contradicts it (if the spec leaves it open or browsers differ, Blitz's choice stands) | One render law | "Q2b and Q2c" notes (c). **Checked** (2026-11-23): `clip-path` clips fixed descendants, as CSS Masking 1 §1.1 says (it clips the element's descendants): Blitz's behaviour stands. The `clip` property does **not** clip a fixed or z-indexed descendant painted by an ancestor stacking context, which Masking 1 and the WPT reftest `clip-fixed-pos-transform-descendant-001` require: a bug, **not patched** (large: `clip` would join 0025/0026's clip chain; options in "Q2e to Q3c" below; no app uses `clip`) |
| Q2h | `overflow: clip` on one axis paints clipped on both axes | One render law | "Q2b and Q2c" notes (d). **Done** (2026-11-23, patch rule: a bug, `overflow-x`/`overflow-y` are per axis in CSS Overflow 3): Blitz patch 0030, `queue/effects` (pixel golden); see "Q2e to Q3c" below |
| Q2d | A disabled `fieldset` disables its controls (Blitz does not model it; the removed router workaround did) | HTML behaviour; no app uses `fieldset` yet | "Q1 and Q2" below. **Done** (2026-11-23): Blitz patch 0023, `tests/blitz/queue/fieldset.scm`; see "Q2a, Q2d and Q3" below |
| Q3 | Accessibility gaps: `aria-hidden` nodes (the culled-list spacers) still on AT-SPI; accesskit_unix does not map expanded, sort direction or active descendant; 0010's `aria-sort` and `aria-activedescendant` untested | Screen-reader users see junk nodes and miss widget state in `packages/ui` | M6 deviations (3), (4); patches README coverage. **Done** (2026-11-23): Blitz patch 0024, accesskit_atspi_common patches 0001–0003 (`platforms/blitz/patches/accesskit`), the a11y check; see "Q2a, Q2d and Q3" below |
| Q3a | Focus from code ignores disabled: `set_focus_to` (`Ctx.focus!`, AccessKit's Focus action) does no check, because Blitz's `is_focussable` means "in the Tab order" and would also refuse `tabindex=-1`. Separate "focusable" from "sequentially focusable" (HTML's two notions) and check the first | HTML behaviour; a disabled control must not take focus by any path | "Q2a, Q2d and Q3" notes. **Done** (2026-11-23, patch rule: a bug, HTML focusing steps return for a target that is not a focusable area): Blitz patch 0031, `tests/blitz/queue/focus.scm`; `Ctx.focus!` stays without a reply, as `focus()`; see "Q2e to Q3c" below |
| Q3b | A control disabled while it has the focus keeps it; browsers move the focus away (to the body) | HTML behaviour | "Q2a, Q2d and Q3" notes. **Done** (2026-11-23, patch rule: missing feature, HTML's focus fixup in "update the rendering"): Blitz patch 0032 and the host's dispatch of what Blitz queues while ops apply, `queue/focus`; see "Q2e to Q3c" below |
| Q3c | The remove-the-patch checks of anyrender 0001/0002 ran before `patched_crate` touched files, so a removed patch may not have rebuilt; run them again | The coverage claims of the anyrender README | "Q2a, Q2d and Q3" notes. **Done** (2026-11-23, no patch): without 0002, and without both, the crate was rebuilt and the host failed to build; the claims stand (anyrender README); see "Q2e to Q3c" below |
| Q3f | The `clip` property does not clip fixed or z-indexed descendants of a box that is no stacking context (a bug against CSS Masking 1 and WPT `clip-fixed-pos-transform-descendant-001`). Fix: make `clip` part of the clip chain of 0025/0026 (about 150-200 lines). Deferred (2026-11-23): `clip` is deprecated and no app uses it; do it when one does | One render law | "Q2e to Q3c" notes |
| Q3g | Smaller gaps left by 0028-0032: focusability ignores "being rendered" and `inert`; a box with `backdrop-filter` draws its outline and shadow outside the opacity layer; a box whose shadow alone is on screen is culled; a change of only the root's `overflow` does not damage the body's layout; the viewport draws no scrollbars; `clip-path` is not hit-tested | Bugs or missing features against the specs; take them when an app meets one, or in a later sweep | "Q2e to Q3c" notes. **Done** (2026-11-24): focusability (Blitz patch 0050: HTML focusable area, "not inert", "being rendered"; CSS Display 4 `visibility`), the backdrop-filter outset and the shadow-only cull (0048: CSS Color 4 `opacity`; a cull must not hide what paints), `clip-path` hit testing (0049: CSS Masking 1 "Clipping does affect hit testing"). **Dropped:** the root's `overflow` change (measured: the body is laid out again without a patch; 0029's note was wrong). **Left:** viewport scrollbars, row Q3h. See "Q3g" below |
| Q3h | The viewport draws no scrollbars. Blitz's overlay scrollbars (per scroll container) are behind its `scrollbars` feature, off by default and not enabled by the host, so no box shows one either. Design and size in "Q3g" below (about 200 lines of code and 120 of tests, over the 300-line limit of the sweep) | A missing feature of an opt-in Blitz feature; take it with a decision to enable `scrollbars` in the host | "Q3g" notes. **Done** (2026-11-25): the host enables `scrollbars` (Blitz's choices accepted), and Blitz patch 0051 paints the viewport's thumbs (CSS Overflow 3 "scrolling mechanism"; CSS Scrollbars 1: the root's `scrollbar-width` and `scrollbar-color` apply to the viewport). See "Q3h" below |
| Q3i | (found 2026-11-26 by the flip #size mirror, 4ed6030) A `<button>` with `display: block` and `width: auto` fills its container's width in Blitz (200 px in `tests/parity/flip`); Chromium sizes it to its content. HTML (Rendering, "The button element") says a button's used width with `auto` is fit-content, so this looks like a spec bug. Check the spec text, then patch Blitz if it holds; the flip apps work around it with `width: 100px` (both twins, so no script depends on it) | Bug against the HTML rendering rules, if confirmed | A desktop script with an auto-width block button whose rect equals the web's; the flip workaround can then go. **Done** (2026-11-26, patch rule: bug against HTML 15.5.3 button layout, "If the computed value of 'inline-size' is 'auto', then the used value is the fit-content inline size", for `display: block` too): Blitz patch 0053 (block layout only; flex, grid and absolute buttons as Chromium), `tests/blitz/queue/buttons.scm`; the flip twins dropped `width: 100px`. See "Q3i" below |
| Q3d | ~~Clicks on a disabled fieldset's own box~~ | **Dropped** (2026-11-23, patch rule): browsers differ (Firefox dispatches them), so Blitz's behaviour stands | "Q2a, Q2d and Q3" notes |
| Q3e | The a11y step refuses a work directory over 80 bytes (the bus socket path), so it cannot run in a git worktree under `.tmp/`; put the private bus socket in a short directory (for example under `$XDG_RUNTIME_DIR` of the private session) | Clean-worktree verification of a11y changes | manager, 2026-11-23. **Done** (2026-11-23): the bus sockets go in a new `$XDG_RUNTIME_DIR/boink-a11y.XXXXXX` (0700, removed at the end); `blitz-a11y` and `dvui-test-window` pass in a worktree with a 128-byte path (work directories of 150 and 148 bytes); see "Q0, D4c-1 and Q3e" below |
| Q4 | `accent-color` (Stylo ships it for Gecko only) | Tailwind `accent-*` does nothing on the desktop; apps must add a `color` | M3 notes; patches README "Not patched". **Done** (2026-11-23, patch rule: missing feature, CSS UI 4 §7.1 defines `accent-color` for all elements and "The UA should use the specified accent-color"): a new carried series `platforms/blitz/patches/stylo` (0001: the property built for Servo), Blitz patch 0033 (checkbox and radio accent), `tests/blitz/queue/accent.scm` (pixel golden, Tailwind `accent-primary` included); see "Q4 and Q6" below (follow-up: the tick's contrast on a light accent) |
| Q5 | Large documents after D1: a table cell change rebuilds the whole table (30 ms at 10k rows), the first mount costs about 190 ms at 10k rows, AccessKit rebuilds its whole tree each frame while a screen reader listens | What still grows with the document (8.1 D2) | Perf pass notes. Performance, not behaviour: patched only where the cost is a defect (work that grows with the document for a local change) **Done** (2026-11-24, measured; two defects fixed, one gated, the rest decided): Blitz 0040 (a list's markers were all shaped again after any change inside it: edits app at 10,000 rows, resolve 30–32 → 7–9 ms), 0041 plus the window's frame gate (the AccessKit tree only after a frame that may change it: no rebuild on colour-only hovers, idle and paint-only frames); 0039 counters; the incremental AccessKit tree is large (options in the notes); see "Q5: large documents" below |
| Q6 | Wayland window creation 165 to 200 ms per window (sctk-adwaita runs `dbus-send` and `fc-match` for each window) | Multi-window startup; the rest of the first frame is now shared | M7 notes. Not Blitz: look for a fix in our host's winit setup first; patch sctk-adwaita only for a defect. **Measured, accepted** (2026-11-23, no change): launched normally, a Wayland window is created in 31–38 ms (median 32), about 25 ms of it sctk-adwaita's four subprocesses; the 165–200 ms (here 190–232) happen only when the app is started from a snap-confined process (VS Code's snap terminal), where xdg-desktop-portal needs 110–130 ms to answer, so both of sctk-adwaita's `dbus-send` queries hit their 100 ms timeout. Not a defect under the patch rule (the answers can change while an app runs; the timeout is sctk-adwaita's choice), and no winit option avoids them; see "Q4 and Q6" below (follow-up: the system colour scheme on Wayland) |
| Q4a | A control keeps legible contrast with its accent (CSS UI 4: "The UA must maintain contrast for legibility of the control"): Blitz's tick stays white on a light accent | A missing feature against the spec | "Q4 and Q6" notes. **Done** (2026-11-23, patch rule: a bug against a "must", CSS UI 4 §7.1): Blitz patch 0034 (the tick and the radio button's gap turn black when white's contrast with the accent is under 3 and black's is higher, Chromium's rule), rows `light` and `dark` of `tests/blitz/queue/accent.scm`; see "Q4a and Q6a" below |
| Q6a | `prefers-color-scheme` is always `light` on Wayland: winit-wayland reports no theme and sends no `ThemeChanged`. The host reads the portal's `color-scheme`, follows its `SettingChanged`, and gives each window the theme (which also saves sctk-adwaita's query per window) | A missing feature (Media Queries 5); dark mode follows the desktop | "Q4 and Q6" notes. **Done** (2026-11-23, patch rule: missing feature, Media Queries 5 `prefers-color-scheme`; no carried crate patched): `platforms/blitz/host/src/portal.rs` (zbus from accesskit_unix's tree), on Wayland and X11 (winit reports no theme on either); `tests/blitz/theme` (a fake portal in a private D-Bus session, 6 cases, in `blitz-window`), `tests/blitz/queue/scheme.scm`; `examples/blitz/todos_l3/todos.roc` follows the system scheme; see "Q4a and Q6a" below |
| Q4b | A translucent `accent-color` must be pre-composed over the Canvas colour first (CSS UI 4 7.1); Blitz paints it as is | A bug against a "must" | "Q4a and Q6a" notes. **Done** (2026-11-23, patch rule: a bug against a "must", CSS UI 4 §7.1): Blitz patch 0038 (the accent composited over Stylo's Canvas for the used scheme; the tick chosen for the result), row `half` of `tests/blitz/queue/accent.scm`; see "Q8a, Q8b, Q8c and Q4b" below |
| Q6b | Roc apps cannot read the colour scheme (only CSS sees it): a platform effect or subscription for `prefers-color-scheme` on web and desktop | A missing app API; shared design with the boink session (core/html) | "Q4a and Q6a" notes. **Design done** (2026-11-24, accepted by the web/boink session): `docs/COLOR_SCHEME_DESIGN.md` (`Html.on_scheme`, `Html.on_reduced_motion`, subscription kind `"media"`, `<boink:media>`). M0 and M1 (web) done. M2 (desktop) done (2026-11-25, `docs/COLOR_SCHEME_DESIGN.md` 9.2): `media` subscriptions take the value from the window document's viewport (portal, `ThemeChanged`), mount values before the first frame; harness steps `scheme`, `motion` and `expect subs`; the shared `tests/parity/media` scripts pass on both hosts; 3 theme cases. M3 (templates, 33f8473) done. **Done** (2026-11-25, M4): `examples/blitz/todos_l3/todos.roc` shows the system scheme from `Html.on_scheme` in its Theme label ("Theme: system (light)", "Theme: system (dark)", "Theme: dark" when forced), checked after each `scheme` step of `tests/blitz/queue/scheme.scm`; `tests/lsp/client.py` completes `<boink:media>` through the server. Commits: M0 17357a2, M1 3964902, M2 39dfc80, M3 33f8473, M4 this one; results in `docs/COLOR_SCHEME_DESIGN.md` 9 |
| Q9 | W5 desktop side, when W5 lands: `say!` kind 10 (`ctx.edit!(op, nums)`) calls a new hosted `Host.edit! : Str, Str => {}` in all four platform flavors, and the host passes it on to the engine's `addEdit` synchronously, during the act (never queued after actEnd). Desktop tests and code that match an each's view or ops follow the new stored mark (a KEYED "\\u(1)=" op before every L3 each). Gates: blitz-test and the allocation gate with reports (re-recorded with reasons), a list edit test that shows a report applied, and one that falls back | Shared step W5 (the boink session, 2026-11-23) | W5 commit. **Done** (2026-11-24): "Q9" notes; follow-ups Q9a, Q9b |
| Q9a | **Done** (2faaf36; exit-heap 1024 removed with Q11). The engine never frees its edit report lists (`EDIT_OPS`, `EDIT_NUMS`, `EDIT_UPDATED` in hostlib/engine): an engine entry that frees them at deinit, or `freeAllTemplates` doing it. Until then `tests/blitz/sets/edits.txt` allows `exit-heap 1024` | Every script with a reported edit leaves ~400 bytes at exit; the harness checks 0 | "Q9" notes; an engine change (the boink session) |
| Q9b | No desktop example uses `Html.on_edit` yet: TodoMVC's destroy and clear, and biglist (no list edits today), could report their edits | The saving shows only in the test app | "Q9" notes. **Done** (2026-11-24): `examples/blitz/todos_l3/todos.roc` reports its add (`Html.on_edit` `Append`, `=todos`) and has label scopes; destroy stays drop self, and the example has no clear-completed. m3/todos 367 -> 145 hole and keys calls (an add 17 to 23 -> 11, a blank add 23 -> 4), m3/todos-look 125 -> 63; `m3/todos.add` 6 / 456 -> 6 / 416; goldens unchanged; see "Q10, Q13, Q9b and Q8d" below |
| Q8d | Stylo 0004's stale-value half covers elements only; pseudo-elements get only the reordering half | A bug against CSS Transitions 1 3, for pseudo-elements | "Q8a, Q8b, Q8c and Q4b" notes. **Done** (2026-11-24, patch rule: a bug, CSS Transitions 1 §3, the owning element a pseudo-element by CSS Transitions 2 §3): Stylo 0007 (the pseudo-element's after-change style with its animations, and 0004's stale-value half for pseudo-elements); `#m3::before` in `queue/anim_mix.txt`; see "Q10, Q13, Q9b and Q8d" below |
| Q10 | `fsprobe` flake in blitz-test: "child alive" instead of "child gone", a child-process timing race in `--boink-run` (seen once, 2026-11-24) | A flaky test is a defect; find the race | "Q8a, Q8b, Q8c and Q4b" CI notes. **Done** (2026-11-24): a canceled `run` returned before its child was reaped (and a scope end before its spawned child was); now both wait, shielded from the cancel, for the reap (a scheduler shielded wait); fsprobe waits for the pids instead of fixed times. Real suite 30 of 30 beside a cargo build; see "Q10, Q13, Q9b and Q8d" below |
| Q11 | W6 desktop measurement (asked by the boink session, 2026-11-24): `BOINK_ENGINE_GATES=0` in host/build.rs beside BOINK_ENGINE_SETS; text size of the engine object and of a linked app (counter, todos) both ways; with gates off, desktop test and its sets, scopes, allocs and edits steps pass (a gated form still works as a child); E3: copies of todos, switch_keys (perf/keys) and sets/edits with each -> each_eq (focus -> focus_eq), hole calls and allocs per step against the originals; ticker.roc:236 each_with wrapped in `Html.scope("exchanges|shared", ...)` so it stays labelled when W6 drops the fingerprint, with no more hole calls. The note at line ~1467 ("each_eq is the default of its lists") describes DVUI, not this host: correct it. Proposed rule: no saving with labels and reports, plus an allocation cost, means the desktop default stays `each` and gates become opt-in or compiled out by size | Shared step W6 | After Q9. **Done** (2026-11-24): gates off -4,963 bytes of engine text, about -5 KB per app (0.017 %); blitz-test passes with gates off; with labels and reports `each_eq` saves no hole call and costs allocations, so the default stays `each` and the gates stay compiled in, opt-in. The ticker wrap raised its hole calls 233 -> 310 and is not applied (W6 case 3 reaching task writes). A transparent gate loses the reports of its `each` (engine). See "Q11 and the Ui labels" |
| Q12 | W6 landed 2026-11-24 (29f8322..788231a, boink 0.13.0); replacement list received: ticker `Html.scope("exchanges|shared", each_with(...))` with `Html.scope("@local", ...)` around row elements that write only their row (gate <= 233); engine.zig `hint_quiet` becomes "on_select"; comment and doc mentions of removed forms (labels.roc:16, uiscript.rs:374, blitz.sh:1103, DESIGN.md, comparison-terracotta-roc-gui.md, improve-C-effects-tooling.md, blitz-design.md ~1462/1526/3023); replacements in CHANGELOG. W6 migration (the user's W6 decisions, 2026-11-24): these forms are removed outright, with no aliases: `focus_keyed`, `focus_shared`/`focus_with`, `each_shared`, `each_*_eq` in Html, `.quiet()` (replaced by a new label form for item writes that change no list), and the `on_at` family. The `each_with` fingerprint goes. `packages/ui` list widgets get a labels argument: now, with Q11 (the boink session, 2026-11-24): the two widgets with an `each_with` (Ui.roc ~100 and ~518) take `labels : Str` (the caller's list path and the shared state the items read, as a pair, e.g. "rows|sel"), and wrap the `each_with` in `Html.scope(labels, ...)`; gate: the hole calls of the Ui examples and tests that use them do not rise on the sets host; send the final signature to the boink session for the W6 docs. Ticker (`tests/blitz/sched/apps/ticker.roc` ~236): apply the form the replacement list gives, most likely `Html.scope("exchanges|shared", ...)` once W6 narrows an item's write under a pair scope to its local side (Q11 measured 233 -> 310 hole calls without that); gate: no more than 233. Migrate the desktop's code and tests (and `packages/ui`) with the boink session's replacement list | Shared step W6 | When the boink session sends the list. **Ui labels done** (2026-11-24): `Ui.select(labels, id, lens, options)`, `Ui.tree(labels, id, label, lens, items)`, and `Ui.table(labels, id, ...)` (its scroll handler wrote all and woke the labelled tree rows); hole calls of every `m5/ui-*` script fall; `examples/widgets_l3/Widgets.roc` updated. See "Q11 and the Ui labels". **Done** (2026-11-24): no desktop code used a removed form; comments and docs updated; `hint_quiet` is "on_select"; the todos toggle takes the item label `[].done` (10 -> 9 hole calls, `m3/todos.toggle` 6 / 568 -> 5 / 480) with a mutant gate in `sets`; hole calls of m5/ui-*, the sets tests and the ticker unchanged from 3fd35de. The ticker's W6 form calls 286 holes against 233 and is not applied: a task node's writes are all (`boink_engine_act_writes`, `runActs`), for the boink session (a probe keeping the subscription's set: 202). See "Q12: the W6 migration" |
| Q12a | Ticker W6 form (`Html.scope("exchanges|shared", each_with(...))` with `@local` around the button and the feed task's `show`): measured 286 hole calls against the gate of 233, because a task started by a subscription keeps the write set "all" (desktop adapter `boink_engine_act_writes` ~536, web `runActs`). A probe returning the subscription's own deps gave 202. Apply the form once the boink session changes both together | Waits on the boink session | "Q12" notes. **Done** (2026-11-24): with 6a6a386 (`runActs`) the adapter's `boink_engine_act_writes` returns the subscription's set; the ticker has the W6 form: 202 hole calls (233 before), golden unchanged; `SCHED_CALLS` in `scripts/blitz.sh` holds it at 233, and with ALL for subscriptions it fails (286) |
| Q12b | `examples/blitz/todos_l3/todos.roc` fails `roc fmt --check` (header order `[Model, init!, keep, view]`) | Hygiene | "Q12" notes. **Done** (2026-11-24): `tools/roc/roc fmt` changed only the header's export order to `[Model, init!, keep, view]`; see "Q5c and Q12b" below |
| Q8e | `get_animations` (Blitz 0037) against Web Animations 1: without `subtree` it must leave out pseudo-elements (6.8), and a finished animation that fills is still relevant (4.6.7). Harness `expect animations` counts the not-finished ones; `#s3`/`#m3` scripts use `subtree`; the host's own check (`uiscript.rs` ~425) and A4's end check filter finished ones | A bug against the spec, found by A3w (2026-11-24) | `docs/ANIMATION_DESIGN.md` 8.2. **Done** (2026-11-24, patch rule: a bug against the spec, Web Animations 1 §6.8 and §4.6.7): Blitz 0045 (no pseudo-elements without `subtree`; a finished animation that fills is listed, state `Finished`) and Stylo 0008 (Servo kept no finished animation, so a forwards fill was lost at the next restyle of its element: a second bug, found by the new test); `expect animations` counts the relevant ones (as `getAnimations().length` on the web), the host's own check (`uiscript.rs` `finish_blitz_animations`) counts only pending and running ones; `#s3`/`#m3` use `subtree`; see "Q8e to Q5d" below |
| Q8f | Event order in 0037: sort by scheduled time, then transitions before animations, then tree order (element, ::marker, ::before, others, ::after), then generation, then property (CSS Transitions 2 4.1, Web Animations 1 4.4 step 6); today it sorts by node id | A bug against the spec, found by A3w | 8.2. **Done** (2026-11-24, patch rule: a bug against the spec): Blitz 0046 (scheduled event time, then the composite order; `get_animations` in composite order too); `parity/anim/anim_starting` now logs s1, s2, s3, then a1, the spec's order; see "Q8e to Q5d" below |
| Q8g | Event data for transition and animation events on both hosts: the property or animation name, then " ::before" for a pseudo-element (decided 2026-11-24: a Tailwind `transition` fires several `transitionend` events a handler must tell apart). The desktop router uses the event's property name and pseudo-element; the web side is the boink session's runtime.js patch (+53 B gzip). Land both together | A missing feature for apps; both hosts at once | 8.2. **Done** (2026-11-24): desktop side in the router (`router.rs` `anim_data`: "opacity", "fadein ::before"), the web side in 0885c66; the parity scripts check the data in `#all` on both hosts; see "Q8e to Q5d" below |
| Q14 | The permanent animation parity test: move `tests/blitz/queue/anim*` to `tests/parity/anim/` (desktop side, `scripts/blitz.sh` paths), add the event logger and `expect text #all` lines; the web driver `tests/e2e/parity.mjs`, `scripts/parity-web.sh` and the CI step are the boink session's. Exact values on both hosts, no tolerance | Holds both hosts to one set of values | 8.2. **Done** (2026-11-24, desktop side): `tests/parity/anim/` (one set of `anim_*.txt` for both hosts, `anim_blitz.roc` and `anim_web.roc`, `anim_tw.css`), run by the desktop as `parity/anim/anim_*` (`scripts/blitz.sh` `script_of`); the harness learned `expect entry` and skips `web:` lines; no line needed a host prefix; the web driver's path change is the boink session's; see "Q8e to Q5d" below |
| Q15 | (LSP) `zig/boink/src/lsp_analyze.zig:761` still offers the mode `\|quiet` in the event completion detail; boink 0.14.0 (W7, 7dae2ea) made `\|quiet` the error QUIET IS GONE. Remove it from the detail | A stale hint (the editor offers a form that is an error) | coordinator, 2026-11-24. Goes with the Q14 agent. **Done** (2026-11-24): the detail reads "modes `\|shape \|full`" |
| D3 | Desktop dev mode level 2 (a real `boink dev --host=blitz`). When the desktop moves to it, reuse the loop in `zig/boink/src/dev.zig` (D1, cca4045): the 100 ms stamp poll (no inotify), the build, and the good/failed decision from roc's summary line (roc exits 0 on errors). Where the web host sends stdin messages, restart the app and write dev-error. For markup without a build: the engine has `devSwap(bytes, view)` (D2, 997ee9e), compiled only when H declares `dev = true`; it takes a new root op list from the host, in the byte format of `devRead` and `zig/boink/src/markup.zig` `encode`. Status: host side done (2026-11-24); boink side done (2026-11-25, fd74f16, `zig/boink/src/dev.zig` `Msg` and `Dev.post`): boink writes the desktop flavors, runs `scripts/blitz.sh dev-host`, builds into `.boink/<app>/blitz/<app>-dev`, and keeps `dev-*` files when it stages. Gate `scripts/dev-blitz.sh` (headless, 21 checks; revert checks: wrong build id, no delete before a start). Follow-up: on Windows, stopApp waits on the quit file with no 5 s limit (deferred with Q7). The contract for boink: (1) Build a template app with the dev host: `BOINK_DEV_HOST=1 scripts/blitz.sh build app.roc` (flavor `ops_dev`, or `ops_keep_dev` with `keep`: `platforms/blitz/ops_dev.roc`, `ops_keep_dev.roc`, the `ops` flavors with `inputs_dir: "targets/dev/"`; `scripts/blitz.sh dev-host` puts the host built with cargo feature `dev` in `platforms/blitz/targets/dev/<rt>/libhost.a`). (2) Start each build's app with `BOINK_DEV_STATE=<app dir>/.boink/<app>/dev-state` (as level 1) and `BOINK_DEV_BUILD=<build>`, dev.zig's build counter (`d.good`). (3) Level 2: write `<dir of BOINK_DEV_STATE>/dev-specs`: the line `specs <build> <seq>` and a line end, then the bytes of `markup.encode(base, new)` as they are (the web's `data` before JSON escaping), `base` always the running build's spec. Write `dev-specs.tmp` and rename it over `dev-specs`. (4) Delete `dev-specs` before a new build's app starts. (5) `reload` (level 1) is the restart of level 1 (SIGTERM or the quit file); `fail` is `dev-error` (level 1). Not stdin: desktop apps read stdin through `hostio` (`read_line!`). The host: the watch thread stats `dev-specs` every 50 ms in the dev host (200 ms in the others, which have no level 2) and wakes the loop only when its stamp changed (no frame from the poll: an idle dev window had 0 host frames); a file with another `<build>` (any build when `BOINK_DEV_BUILD` is unset) or specs that do not fit the build leave the view as it is (stderr says why); else `boink_engine_dev_swap` (adapter, only with `dev`) calls `roc_view` for a fresh root op list and `devSwap`, the ops go to the documents, the windows, their places and the model stay, and the render law stops (its static render is the build's). Size: the engine of the plain host has the same sections as before (text 299,191 bytes; only the numbers of 3 anonymous symbols changed, archive +198 bytes); the dev engine is +5,019 bytes of text, and a TodoMVC app on the dev host is +70,936 bytes (49,065,048 against 48,994,112 bytes on the plain host). The adapter frees the op list and strings of the last swap at deinit (the engine keeps them to the end), so the exit checks hold. Test: `scripts/blitz.sh` `specs_test` (blitz-test, `tests/blitz/dev/specs.txt`; the files made by `tests/blitz/dev/specs.zig` with boink's `markup.zig` on `boink emit` of an edited template): two swaps in a row on a TodoMVC copy (the h1 text, then only the header class: the second against the build's spec), the todos typed before kept with their handlers, a file of another build ignored; `specs_window` (blitz-dev-window): the same files in a real window, no host frame while idle, SIGTERM after the swaps writes the place and the model | One dev loop for both hosts | coordinator, 2026-11-24 (the note); host side 2026-11-24 |
| D3a | Engine support for a dev swap. **Engine done** (web/boink session, 3ae849d): `rootBlock()`, `removeRoot()`, `devDeinit()` (H.dev only; the root stays block 0 also when its generation wraps). **Desktop part open**: delete the adapter work-arounds in `platforms/blitz/engine/engine.zig` (DEV_OPEN, DEV_HEAP, DEV_STRS, devTrack, devMoved, devStrGone, devRemoveRoot, its own devDeinit, the `if (DEV)` hooks in cAlloc, cResize, cRemap, cFree, rocStr, dropStr, dropLowered, onFree); unmount and deinit use `E.removeRoot()`; in `boink_engine_deinit` call `if (DEV) E.devDeinit();` after `E.freeAllTemplates()` and before the LOWERED decref loop. Gate: dev specs tests and exit checks. Also check the finding from the D3a worktree: `scripts/blitz.sh test` hit its 600 s cap in `tests/blitz/real` ("Connection refused" from its local servers); find if it is the worktree (tools link, ports) or a real fault. **Desktop part done** (2026-11-24; "D3a to D3c: result" before section 13): the adapter work-arounds are gone; the finding was the worktree's cold build at the 600 s cap, plus a real fault in `tests/blitz/real/run.sh` (fixed) | The engine owns its own memory and roots | desktop session, with D3c |
| D3b | Done as S6 of the flavor review (web/boink session, 2026-11-24; `.tmp/design/dev-keep-review.md`, a docs file with S1): after their S1 hash, `scripts/blitz.sh` `flavor`/`flavor_of` call `boink flavor` (one generator, `--pick` from a (platform, axes) table), `flavors` writes all 5, and the SDK ships `ops_dev`, `ops_keep_dev` and the dev host. Oracle: the generated files cmp-equal to today. **Done** (2026-11-24; "D3a to D3c: result" before section 13) | Dev mode for SDK users; one flavor generator | desktop session, waits for S1 |
| D3c | dev-specs follow-ups from the channel review (the file poll stays; SSE on the web): a sequence or content check (a stamp of the same length in one mtime tick looks unchanged); measure desktop save-to-paint (target under 100 ms, as D2 on the web), go to a 20 ms poll only if it misses; Windows: retry the rename (deferred with Q7). Move to a socket only if the host must send boink more than stderr, 100 ms is missed at 20 ms, or the message files grow past about 4. **Done** (2026-11-24; "D3a to D3c: result" before section 13): the watch compares the first line too; save to paint 20 to 35 ms at the 50 ms poll, so the poll stays; the Windows rename retry stays with Q7 | Dev mode latency and robustness | desktop session, 2026-11-24 review |
| S7 | After `boink dev --host=blitz`: plain builds stop choosing keep (only boink dev needs it), and `tests/blitz/dev/keep_stage.zig` is deleted (D4e then runs through boink) | One keep path | both sessions. **Done** (2026-11-25; "S7: one keep path" before section 13) |
| Q16 | blitz-window flake: "todos: 11 frames in the idle 3 s" at load 9 (and 8 frames on 2026-11-21), and "5 frames after their end" in the animation check (the rename session's baseline, frames until 2,937 ms). Find the cause: a real extra redraw of the host under load, or a check that load or something else makes wrong | A flaky test is a defect | coordinator, 2026-11-24. **Done** (2026-11-24): load is not the cause: 25 runs at load 7 to 9 (beside blitz-test) and 4 at a CPU load of 24 all gave 2 frames, the same as idle. The checks counted every frame in the window, also frames that the host did not ask for: frames after the user's input on the shared desktop (a pointer that crosses the window changes `:hover` at each element, one frame each) and frames that only the system asks for (winit's Wayland decorations redraw on focus and on a pointer over them, with no event to the app). The host now counts its own frames: a frame it asked for (`OsWin::ask`, or Blitz through the shell) with no window event or system setting change since the frame before; the report adds "N by the host", and both checks use it. A real extra redraw was also found and fixed: the viewport set before the first frame left the document's dirty flag (and the shell's redraw flag) set, so the turn after the first frame asked for a second, identical frame; a frame now takes both flags (`redraw` in `host/src/window.rs`). Idle todos: 1 frame (the system's, on focus), 0 by the host; the check wants 0 (`IDLE_HOST`). Revert checks: without the flag fix, 1 by the host (fails); a host that asks for 40 frames, 38 by the host (fails); 60 frames after the animations' end, the animation check fails. Still open: frames of a CSS transition that a hover starts count as host frames (no window event after the first frame); todos has no transitions, so the gate holds today. If a window-check app gets hover transitions, count the frames of an animation that input started as input frames |
| Q13 | The blitz-window animation check (Q8) flaked under load (frames until 2,881 ms against a 2,000 ms limit at load ~9, 2026-11-24): make it robust to load without hiding a never-idle window (e.g. count frames after the animation's end rather than wall time) | A flaky test is a defect | Q9 CI notes. **Done** (2026-11-24): the host reports the animations' end and the frames after it; the check wants an end and at most 3 frames after it, no wall time; with `resolve(0.0)` it fails ("never ended"); see "Q10, Q13, Q9b and Q8d" below |
| Q5a | Incremental AccessKit tree: any DOM change, scroll or keystroke rebuilds the whole tree (25 ms at 10k list rows, 45 ms long page, 75 ms edits app) while a screen reader listens. Option (c) of the Q5 entry: dirty-node tracking in Blitz plus parent-relative bounds through AccessKit `transform` (~410 lines), with a test that an `accesskit_consumer::Tree` fed incremental updates equals one fed a fresh build over random steps | A defect (O(document) for a local change); decided (c), 2026-11-24 | "Q5" notes. **Done** (2026-11-24): Blitz 0042 (+564 −132; the builder split into one node at a time, change records, relative boxes): at 10,000 rows a DOM change sends 3–17 nodes in 0.01–0.28 ms (whole tree 16–32 ms; 25–47 before), a scroll 1 node, a key 2; edits app 0.03–0.13 ms (whole 45–47); gate test `a11y_updates_match_the_whole_tree` and 9 mutants; see "Q5a and Q5b" below |
| Q5b | In `tests/blitz/perf/q5-biglist.txt` the second and third checkbox clicks on biglist `plain` (10,000 rows) did not register (status 1 done, not 3). Find out whether it is the script, the harness, or a real bug in the host, Blitz or the app | A possible input bug; first in line | "Q5" deviations. **Done** (2026-11-24, no bug): the script. A done row's class is `row done`, so `#list .done` also matched the row and shifted the later matches (the 2nd click unchecked row 2, the 3rd checked row 4: 1, 0, 1 done, at 1,000 and 10,000 rows alike); now `#list input.done` with the status checks back; see "Q5a and Q5b" below |
| Q5c | Our patch 0012 finds an input's `<label for>` by searching the whole document whenever an input with an `id` is sent to AccessKit, so a keystroke in such a field is still O(document): index labels by `for` (kept up to date by mutations); measure at 10k rows first | A perf defect in our own patch | "Q5a and Q5b" notes. **Done** (2026-11-24, patch rule: a perf defect, O(document) per key): Blitz 0044 (an index of labels by `for`, kept by the mutator) and 0043 (a DOM step counter, test support); a key in a labelled field below 10,000 rows 10.4–14.7 ms of AccessKit update → 0.012–0.024 ms; 0042 amended (an inline element among block siblings kept its old box, found by the new label steps); count test and 5 mutants; see "Q5c and Q12b" below |
| Q5d | Blitz panics (`Node::with` unwrap, `node.rs`, upstream code) in the client rects of an inline layout that still holds a removed node: a pointer move (hover dispatch calls `get_client_bounding_rect`) after a `<label>` among block rows was removed and before the next resolve. Find whether the window can deliver an event between op apply and resolve; fix in Blitz (skip ids no longer in the tree, or resolve first) | A crash (bug) | "Q5c and Q12b" notes. **Done** (2026-11-24, patch rule: a crash): yes, the window can deliver an event between op apply and resolve (`ui::deliver` applies pending ops and dispatches at once; a timer or task update applies ops and the resolve waits for the redraw, after winit's input events). Blitz 0047 skips dropped nodes in `inline_fragment_boxes`, as upstream's hit test already does; the resolve workaround in `perf.rs` is removed; see "Q8e to Q5d" below |
| Q8a | Servo-mode Stylo starts a transition when an animation changes a property that also has a `transition` (Tailwind `transition` plus `animate-*` on one element). Decide under the patch rule with the spec text (CSS Transitions 1 3: changes by animations do not start transitions) | Likely a bug against the spec | "Q8" notes. **Done** (2026-11-23, patch rule: a bug, CSS Transitions 1 §3, and CSS Animations 1 §3 for the one its test found): Stylo patches 0004 (transitions updated before animations; no stale animated value in the before-change style) and 0005 (a removed animation's value goes); `tests/blitz/queue/anim_mix.txt`; see "Q8a, Q8b, Q8c and Q4b" below |
| Q8b | Pseudo-elements get no `@starting-style` (Stylo 0003 covers elements only) | A missing feature against CSS Transitions 2 | "Q8" notes. **Done** (2026-11-23, patch rule: missing feature, CSS Transitions 2 §3 and §3.3): Stylo patch 0006, `#s3::before` in `queue/anim_starting.txt`; see "Q8a, Q8b, Q8c and Q4b" below |
| Q8c | Harness timing: `until` does not move the virtual clock, and Blitz's scrollbar fade runs on real time (`expect animating` true about 1 s after a wheel step) | Deterministic tests | "Q8" notes. **Done** (2026-11-23, no patch): `until` moves the clock with its wall time; the scrollbar fade does not happen in our build (the `scrollbars` feature is off: measured), and the one real-time Blitz animation we reach, a smooth scroll, is waited out by the harness; `queue/anim_timing.txt`; see "Q8a, Q8b, Q8c and Q4b" below |
| Q7 | macOS and Windows runs of M7 (`tests/blitz/README-os.md`), and the console window of Windows executables | Deferred by the user (2026-11-22: ignore for now) | M7 notes |

### Q1 and Q2: fixed boxes, transformed rects, disabled clicks (2026-11-23)

Desktop work queue items Q1 and Q2. Four Blitz patches (`platforms/blitz/patches/blitz`,
README sections 0019–0022), a test app `tests/blitz/queue/shapes.roc` with the harness
scripts `queue/fixed.txt` (a pixel golden) and `queue/disabled.txt`, and 15 tests in Blitz's
own `tests/blitz-tests` carried in the patches.

- **Root cause of Q1 (a), the fixed box in a z-indexed fixed layer.** Blitz paints (and hit
  tests) an out-of-flow box with its containing block. CSS 2.1 Appendix E paints it in its
  nearest ancestor stacking context. The two differ when a stacking context lies between the box
  and its containing block: a fixed backdrop in a fixed layer (containing block: the viewport)
  went to the root's stacking context, under the layer, which took its clicks; its z-index
  competed with the layer's siblings; an absolute box in an `opacity` group painted without the
  opacity. **Fix (0019):** that stacking context adopts the box. Ownership: the containing block
  places the box (layout), the nearest stacking context between the box and its containing block
  paints it, or the containing block when there is none. The box's layout parent lists it for
  that stacking context during the paint-tree pass (z-index 0 at the positioned level in tree
  order, others in the z-sorted list), its containing block skips it, and its offset is the
  difference of the two boxes' offsets from the root: no transformed box can lie between them,
  as a transformed box is the containing block of every positioned descendant. Hit testing walks
  the same lists in reverse paint order, so it follows; a flag on the nodes that paint an adopted
  box keeps hit testing and the paint cull from stopping at their bounds (the box is outside
  their overflow). Size: +234 −33 of code.
- **Root cause of Q1 (b), the transformed fixed box.** Hit testing was right: it applies the
  inverse transform (a test in `fixed_in_stacking_context` proves it). `getBoundingClientRect`
  ignored transforms, so the dialog's buttons were reported half the dialog's size down and
  right; the harness aims its clicks at that rect, and so do AccessKit bounds, pointer event
  offsets and any popup placed by a rect. **Fix (0021):** the rect is the bounding box of the
  border box with the transforms of the box and its containing-block chain applied (CSSOM View).
- **Found on the way (0020).** Blitz tested "contained by the root element" as "has no
  containing block", but the root element's layout parent is the document node. So on a
  scrolled page every fixed box was hit at its unscrolled place and a z-indexed fixed box
  scrolled away when painted. Fixed with `Node::is_root_element_box`; 0021 keeps a fixed box's
  rect in the viewport the same way. One upstream test encoded the old behaviour (client
  coordinates to the hit test) and is corrected in the patch.
- **Q2 (0022).** `handle_pointerup` queues no `click` for a target that is, or is inside, a
  disabled `button`/`input`/`select`/`textarea` (`BaseDocument::is_in_disabled_form_control`),
  so no activation behaviour and no `dblclick`; pointer events still go out. With 0007 a
  disabled control cannot take the focus, so 0009's Enter/Space activation cannot reach it;
  0009 now uses the same test, which matters only for a control disabled while focused. The
  router's `disabled_control` arm is gone. Deviation: the router also treated anything inside a
  disabled `fieldset` as disabled; Blitz does not model `fieldset` disabling (patches README,
  "Not patched").
- **Tests.** `queue/fixed`: the layer's OK button is visible and clickable, a click on its
  backdrop closes it; the centred dialog's rect and its buttons' clicks; a fixed bar after the
  document scrolled 300 px (rect, click, pixel golden). `queue/disabled`: a disabled button, its
  text, a double click and a disabled checkbox give no click (nor to the clickable card around
  them); the enabled button's click bubbles. Removing patches from `series` (2026-11-23):
  without 0022, `queue/disabled` and `m3/textsync` fail; without 0021, the rect and every click
  in the centred dialog; without 0020 and 0021, the pixel golden; without 0019–0022, the layer's
  lines. The web e2e has no case of these shapes; the same markup in Chromium behaves as the
  scripts expect (CSS 2.1 Appendix E, CSSOM View, HTML's disabled controls).
- **`packages/ui` workarounds that could now go** (not changed here): the dialog's backdrop and
  box could sit in one fixed, z-indexed layer (`ui.css`: the comment on `.ui-backdrop.ui-dim`
  and the separate `z-index: 20` / `21`); the dialog could be centred with `top: 50%; left: 50%;
  transform: translate(-50%, -50%)` instead of `--ui-dialog-width` and `left: calc(50% -
  var(--ui-dialog-width) / 2)`, so a dialog of any width is centred.
- **Left (patches README, "Not patched").** Clips: Blitz clips a box by the clips of the box that
  paints it, where a browser clips an out-of-flow box only by those of its containing-block
  chain, so an adopted fixed box in a small `overflow: hidden` layer is cut to the layer (a
  per-item clip chain in `blitz-paint` would fix this and the older cases). Blitz clips an
  opacity group to its border box.

### Q2a, Q2d and Q3: the dialog's layer, disabled fieldsets, accessibility (2026-11-23)

Desktop work queue items Q2a, Q2d and Q3. Two Blitz patches (0023, 0024; patches README), a new
carried series of three `accesskit_atspi_common` patches (`platforms/blitz/patches/accesskit`,
its own README, applied by `scripts/blitz.sh sources` as anyrender's are), a test app
`tests/blitz/queue/fieldset.roc` with `queue/fieldset.txt`, an extended AT-SPI check, 11
Blitz tests and 3 AccessKit unit tests.

- **Q2a (`packages/ui`).** The dialog's `ui-layer` (already in the markup, unstyled) is one
  fixed, z-indexed layer over the window (`z-index: 20`); the dimmed backdrop and the box are
  fixed boxes inside it, painted in tree order (the backdrop's own `z-index` is reset inside the
  layer). The box is centred by `top: 50%; left: 50%; transform: translate(-50%, -50%)`, so a
  dialog of any width is centred; its width is a plain `340px` on `.ui-dialog` (restyle that
  rule) and `--ui-dialog-width` is gone (nothing else used it). Behaviour, keys and ARIA are
  unchanged (`m5/ui-dialog` passes unchanged: its clicks aim at the transformed rects, 0021).
  The dialog's focusable-field selector uses `:not(:disabled)` instead of `:not([disabled])`, so
  a field in a disabled fieldset is skipped on both platforms. **Goldens changed:**
  `m5/goldens/ui-dialog.rects` (the layer is `0,0 640x720`, no longer a static `8,542 624x0`;
  the dialog and its content move from `y 144` (`top: 20%`) to `y 296`, vertically centred:
  `(720 − 127.8) / 2`; x and sizes unchanged) and `ui-dialog.png` (the same move; the dim and
  the box are painted as before). `ui-look.expected` is unchanged.
- **Q2d root cause.** Blitz kept `:disabled`/`:enabled` in the element state from each
  control's own attribute only; focusability (0007), click suppression (0022), the AccessKit
  flag and form submission each read the attribute again. Nothing modelled a fieldset. **Fix
  (0023):** the element state is the one record of "actually disabled" (HTML), kept by the DOM
  layer for controls and fieldsets: `BaseDocument::update_disabled_states` recomputes a subtree
  from the attributes and the disabled fieldsets above it (not inside their first legend), with
  state snapshots so Stylo restyles only dependents; the mutator calls it on a `disabled`
  attribute change, on insertions, moves and removals under a disabled fieldset or of a legend
  child of one, and on clones. Every reader now reads the state, including the pointerdown,
  which focused a disabled text field and moved its caret (found by the harness script). As
  Servo does it (element state updated by the fieldset and on tree changes), not by a matching
  rule that walks ancestors, which would leave Stylo's invalidation without a state change to
  follow.
- **Q3 (a) root cause.** The `aria-hidden` spacers were never on AT-SPI: Blitz sets AccessKit's
  hidden flag, and `accesskit_consumer::common_filter`, which every adapter uses, drops hidden
  subtrees (checked with the consumer on a tree with a spacer). The "unknown" objects M6 saw
  were comments (every non-element, non-text DOM node became an `Unknown` node) and elements
  with no role of their own (`span`, `body`, `html`): 29 in the widgets app, one between every
  two rows of the culled table. **Fix (0024):** comments have no node; role-less elements are
  `GenericContainer`, which the adapters leave out (children go to the parent), as browsers do.
  The filter for `aria-hidden` stays where it is: in AccessKit, which knows the flag's meaning
  on every platform.
- **Q3 (b).** The versions in use (accesskit 0.25.2, consumer 0.39.2, atspi_common 0.21.1,
  unix 0.24.1) are the latest releases, and AccessKit's `main` (2026-11-21) maps none of these,
  so the mapping is patched where it lives, in `accesskit_atspi_common` (accesskit_unix only
  serves it over D-Bus): 0001 `aria-expanded` → `expandable`/`expanded` states, 0002 `aria-sort`
  → object attribute `sort`, 0003 `object:active-descendant-changed` from the focused container
  when its active descendant takes the focus. The active descendant itself was already mapped by
  `accesskit_consumer` (it is the focused node; the container is not focused), which M6
  deviation (3) missed.
- **Q3 (c).** `check.py`'s widgets check: no unknown objects and only rows under the table
  (a); tree item and combo box expandable, the opened combo box expanded (b, 0001); the column
  headers' `sort` none, then City ascending and descending (0010, 0002); the select focused over
  AT-SPI (`grab_focus`), opened: option Pear focused, the combo box not, and an
  `object:active-descendant-changed` from it naming Pear, received through a GLib event listener
  (0010, consumer, 0003).
- **Tests and remove-the-patch checks** (2026-11-23). `queue/fieldset`: without 0023 it fails at
  its first line (`:enabled`) and a disabled button logs its click. The a11y check: without the
  accesskit series the six expanded, sort and event checks fail; without 0023–0024 and with
  0010's `aria-sort` and `aria-activedescendant` lines removed (a mutant of the checkout), the
  unknown-object, table-children, sort and active-descendant checks fail. Blitz tests:
  `fieldset_disabled` 7 (6 fail without 0023), `accessibility_generic` 4 (3 fail without 0024).
  AccessKit unit tests: 3, each fails without its patch.
- **Found on the way.** `scripts/blitz.sh`'s patched crates (anyrender_vello since M7, now
  also accesskit_atspi_common) are unpacked with their packing times, older than any build, so
  cargo took a source made again with fewer patches as unchanged and kept the patched build: the
  first remove-the-patch run of the accesskit series passed silently, and the anyrender checks
  recorded in M7 could have too (not re-run). The unpacked files are now touched; the unpacking
  is one `patched_crate` function for both.
- **Deviations.** The brief named accesskit_unix; the patches are to `accesskit_atspi_common`,
  where the mapping is. `option`/`optgroup` disabling is not modelled (Blitz has no `<select>`
  popup). The sort attribute sends no change event (the adapter has no attributes-changed
  event).
- **Left.** Programmatic focus (`Ctx.focus!`, AccessKit's Focus action) of a disabled control
  still focuses it: `set_focus_to` checks no focusability, and Blitz's `is_focussable` means
  "in the Tab order", so a `tabindex="-1"` element (the dialog box) would be refused too; the
  fix needs the two notions apart. A control that becomes disabled while focused keeps the focus
  (browsers run the focus fixup rule).

### Q2b and Q2c: clips by the containing-block chain, opacity groups (2026-11-23)

Desktop work queue items Q2b and Q2c. Three Blitz patches (`platforms/blitz/patches/blitz`,
README sections 0025–0027), a test app `tests/blitz/queue/clips.roc` with the harness script
`queue/clips.txt` (two pixel goldens and hit checks), and 13 Blitz tests
(`tests/blitz-tests/tests/clip_chain.rs`).

- **Root cause.** Blitz pushed an overflow clip as a layer around the contents of the box that
  clips, and hit testing clipped only in-flow children: a box was clipped by the boxes that
  *paint* it. CSS clips a box by the boxes on its *containing-block chain* that clip their
  contents (Overflow 3; Chromium's and Gecko's clip trees are built from that chain). The paint
  tree leaves the chain in two ways: a stacking context paints the out-of-flow boxes it adopts
  from a containing block above it (0019), and lifts z-indexed boxes past static boxes. So,
  found by probes before the fix: a fixed backdrop in a small fixed layer that clips was cut to
  the layer (Q2b); a `relative z-10` box inside an `overflow: hidden` static box overflowed it,
  painted and hit (older than 0019); an absolute box in a `relative overflow-hidden` box was hit
  outside the box, where nothing paints. Q2c: the opacity (and filter) layer was clipped to the
  border box (an upstream TODO), losing adopted boxes and in-flow overflow outside it.
- **Design.** Effects and clips follow different trees, as in browsers: effects (opacity,
  filters, masks, clip paths, blending, the `clip` property) apply to all a stacking context
  paints, so they stay layers nested by the painting recursion; overflow clips follow the
  containing-block chain. (1) *Which boxes clip whom*: `blitz_dom::next_clip` walks a box's
  chain from its containing block and finds the next box that clips, stopping at a given box;
  `Node::content_clip_axes` is the one rule of which boxes clip (overflow, `contain: paint`,
  replaced elements, text inputs; never the root element), shared by painting and hit testing.
  (2) *Painting (0025)*: the painter keeps the stack of layers it pushed (`ClipStack`): overflow
  clips named by the box that clips, and effects. Before it paints a box it pops and pushes clips
  until those in force are exactly the box's chain. A child laid out against its painter shares
  the painter's contents' clips (an O(1) check, the common case); others walk their chain until
  the painter. Vello layers are a strict stack, and the clips below an effect apply to all
  inside it, so before a box pushes an effect the clips are set to its own chain, which all it
  paints shares, unless it paints an adopted box (`PAINTS_ADOPTED_BOXES`): an adopted box's
  chain is a prefix of its painter's (its containing block lies on the painter's chain, and no
  transform lies between), so the clips above the enclosing effect are popped first and pushed
  again inside where needed. Clip geometry is recorded when the box that clips is painted; a box
  lifted past one that is not painted yet (z-index −1) places it as hoisted children are placed.
  The culling rectangle follows the same chain. (3) *Opacity groups (0027)*: the layer covers
  the border box, the scrollable overflow and the lifted boxes, within the visible region under
  the clips in force (the whole visible region when the box paints an adopted box); a clip and
  an alpha in one Vello layer, so no extra layer. A backdrop filter keeps the border box.
  (4) *Hit testing (0026)*: the same rule: `hit_inner` carries whether the point is outside a
  clip of the node; a child laid out against the node shares its contents' answer; other
  children walk their chain, and the point is mapped into each box that clips (down its
  containing-block chain, as hit testing places boxes) once per hit test. A clipped node is
  still tested for the adopted boxes it paints.
- **Size.** 0025: code +548 −99 (`clips.rs` 172 lines, `render_element` reshaped, docs), test
  +168. 0026: code +168 −31, test +68. 0027: code +54 −10, test +77. Carried, not sent
  upstream; rebase risk high for 0025 (every new layer upstream adds in `render_element` must
  go through `push_effect_layer`).
- **Tests and remove-the-patch checks** (2026-11-23). `queue/clips`: a fixed backdrop in a
  small fixed layer that clips (covers the viewport, hit far from the layer; golden
  `clips-layer.png`), an absolute box escaping an opacity group (painted at the group's opacity;
  golden `clips.png`), boxes adopted by a small layer that clips with a clip, a transform and a
  scroll container (scrolled with `wheel`) on their containing-block chain (painted and hit
  inside the outer clip, not outside, not cut to the layer), a z-indexed box in a static clip and
  an absolute box in a positioned clip (not hit outside). Without 0027: both goldens fail (3,600
  pixels, the escaped box). Without 0026–0027: the hit lines fail (the z-indexed and the
  positioned-clip boxes take clicks outside their clips). Without 0025–0027: hits, and 117,500
  pixels of `clips-layer.png` (the backdrop cut to the layer). Blitz `clip_chain`: 13 tests, 11
  fail without their patch, 2 guard (hits on 0019's backdrop, an opacity group inside a clip
  stays clipped). `queue/fixed` passes with any of them removed. Upstream checks (README): blitz-tests 424
  passed, the same 2 failed; blitz-dom 131 passed, the same 1 failed; blitz-paint 12 passed;
  `cargo check` of the README's crates with no new warnings. The scripts expect what CSS specifies
  (Overflow 3, CSS 2.1 Appendix E, Color 4 `opacity`); not run in a browser in this session.
- **CI** (2026-11-23, `CI_TIMEOUT=900`, one step at a time): blitz-window, blitz-windows,
  blitz-dev-window, blitz-a11y, blitz-cross and blitz-release-smoke pass. blitz-test
  fails on two lines that come from the shared queue's uncommitted W4 work in `hostlib` and
  `packages/core`, not from these patches: `m0/lists` (the order of an ATTR and a REMOVE op; the
  M0 scripts run without Blitz) and `m3/todos` (6 allocation calls for `remove`, limit 5; the
  same with 0025–0027 removed). Its other 46 harness scripts pass, every pixel and rect golden
  included.
- **Deviations.** The clip region is unchanged (the rounded padding box on both axes when
  either clips; hit testing clips per axis, as before). The brief's "per-item clip chains" are
  computed per box at paint time from the chain rather than stored on paint items: the paint
  tree stays topology only (0019's rule), and a box's chain is one pointer walk, usually zero.
  Hit testing now also clips at `contain: paint`, images and text inputs, as painting does.
- **Follow-ups (not in the queue table).** (a) Opacity, clip paths and masks are not applied to
  a box's own outline and outer box shadow (drawn before those layers, as upstream does): an
  `opacity: 0.5` card's shadow paints at full strength. (b) Blitz does not propagate the body's
  `overflow` to the viewport, so `body { overflow: hidden }` clips at the body's box, and since
  0025 also the z-indexed boxes inside it (no app here sets it). (c) The `clip` property and
  clip paths are treated as effects (they clip all their box paints, fixed descendants included);
  check Chromium's handling of fixed descendants of `clip` (its `CssClipFixedPosition`). (d)
  `overflow: clip` on one axis paints clipped on both (an upstream simplification).

### Dev mode level 3: the model kept over a rebuild (D4a desktop, D4c; 2026-11-23)

The desktop parts of `docs/DEV-MODEL-KEEP.md` (sections 6 to 8; the decisions of 8.1 are
fixed): the platform side (D4a on the desktop) and the host (D4c). Core's `Keep(m)` alias and
boink's generated `keep` lines are the boink session's (D4a core, D4b), not done here.

- **Platform.** `main.roc` provides `roc_keep_save : Box(Model) -> Try(Str, Str)` and
  `roc_keep_load : Str, Box(Model) -> Try(Box(Model), Str)`; the plain platform returns
  `Err("no keep")` from both, so the one prebuilt `libhost.a` links against every app. The glue
  of both languages has the two `Try` layouts (`KeepSaveForHostResult`, `KeepLoadForHostResult`;
  additions only, no other type changed).
- **Flavors.** `scripts/blitz.sh` makes three from `main.roc` (python3, as `crt` uses; one
  function `flavor`, gitignored, made again when they differ): `ops.roc` (as before),
  `keep.roc` (requires `keep : Ctx.Keep(Model)`, the alias in `packages/core/Ctx.roc`, D4c-2;
  and calls it: `|b| (keep.save)(Box.unbox(b))`, `|text, b| (keep.load)(text, Box.unbox(b)).map_ok(|m|
  Box.box(m))`) and `ops_keep.roc` (both requirements: a template app that exposes `ops` and
  `keep`). `build_app` picks by the header's exposes list (`flavor_of`): `ops`, `keep`,
  `ops_keep` or the plain platform; `BOINK_FLAVOR=view` still means the plain platform for all.
  `scripts/blitz.sh flavors` writes all three (the SDK); `ops` still writes `ops.roc`.
  `bin/boink-build` picks the same way, and the SDK ships the three files.
- **Host.** At the start, between `roc_init` and the mount, the engine adapter calls the Rust
  export `boink_host_kept_model(fresh) -> model` (`engine/engine.zig` `boink_engine_start`; the
  only new crossing). Without dev mode or without `<state>.model` it returns `fresh`. With
  them, `dev::kept_model` checks the file against the state file's `model N` (a length that
  differs is a refusal with that reason), then `engine::keep_load(text, fresh)` (one more
  reference on `fresh`, as the callee consumes its arguments): `Ok` mounts the loaded model
  and drops `fresh`; `Err` keeps `fresh`. On SIGTERM, the quit file or the harness's `dev save`,
  `dev::save` first saves the model (`engine::keep_save`: the model with one more reference
  through `roc_keep_save`, the `Str` copied out and freed) to `<state>.model.tmp`, renamed to
  `<state>.model`, then writes the state file with `model N`, then deletes the quit file. A
  save that fails (`no keep`, or the app's own `Err`) deletes an old model file, so a later
  build never loads a model older than the state file.

  | Part | As built |
  |---|---|
  | Model file | `<state>.model` (`dev-state.model`): the text `keep.save` gave, written atomically before the state file |
  | State file | `model N`: N the model file's length in bytes (unknown keys stay ignored by older hosts); none when nothing was saved |
  | stderr, save | `[host] dev: wrote FILE.model (N bytes)` or `[host] dev: model not saved: <reason>` (`no keep` on the plain and `ops` flavors) |
  | stderr, start | `[host] dev: model kept (N bytes)` or `[host] dev: model not kept: <reason>` (for example `InvalidJson("Missing field: entry")`, `no keep`, `the model file has M bytes, the state file says N`); nothing without a model file |
  | Notice | On "not kept": `<div id="boink-dev-notice" role="status">Model not kept: <reason>. The app started fresh.</div>` over every window for 4 s (`dev::NOTICE_MS`), then removed; stderr `[host] dev: notice shown for 4000 ms`, `notice removed` |
  | Flavor | `keep` (or `ops_keep`) when the header exposes `keep`; the plain and `ops` flavors answer `no keep` |

  **The notice is a lighter variant, not the error overlay.** The overlay says the build
  failed and the running app is the old one, so it is opaque and takes the pointer. A
  "not kept" reload is a good build running with a fresh model: nothing is wrong with the app
  and the user goes on using it, so the notice is a banner at the bottom (inline style, dark
  with an amber edge, `pointer-events: none`, a z-index one below the overlay's so a later
  build error covers it) that leaves the app usable, and goes away by itself. Like the overlay
  it is an element after `<body>` in each document (also windows opened while it shows), so
  the app's DOM, the render law and the ops do not see it; `role="status"` makes a screen
  reader read it politely. The window loop shows it in its first turn (`dev::apply_notice`);
  the `boink-dev` thread wakes the loop when its time is up (it polls every 200 ms already).
- **`init!`'s tasks reach the kept model** (checked, not only inferred). In the window and the
  harness `engine::start` runs before the real task host starts, so a task `init!` starts is
  recorded (`tasks::start_task` in `Mode::Record`) and started by `enable_real_as` after the
  mount; its writes go through `boink_engine_write_compute` on the engine's model then, the
  kept one. `tests/blitz/dev/keep_init.roc` counts starts in `boots` from such a task:
  after a kept reload it shows `boots 2` (1 saved + this start) and the saved `count 3`; a
  write to the fresh model would give `boots 1`, no load `count 0`.
- **todos keeps its model.** `examples/blitz/todos_l3/todos.roc` exposes `keep` (the derived JSON
  codec: `save: |m| Json.to_str_try(m).map_err(Str.inspect)`, `load: |text, _fresh|
  Json.parse(text).map_err(Str.inspect)`), so `build` gives it the `keep` flavor; the a11y
  step and the SDK's `roc build` use the plain platform, which ignores `keep`. `Json.to_str_try`
  rather than the doc's `to_str`: the interface's `save` returns a `Try`, and `to_str_try` also
  covers a model with `F64`.
- **Tests** (`scripts/blitz.sh dev`, in `test`; `keep_test`):
  - todos: `keep-save.txt` (3 todos typed, one toggled, a draft, the dark theme, 500x400,
    `dev save`: the model file holds the JSON and its length is the state's `model N`);
    `keep-load.txt` (the next run: the 3 todos, the toggle, the draft, dark, no notice; typing
    still works); the same state without the model file fails `keep-load.txt` (a fresh start,
    no `kept`/`not kept` line);
  - the field rename: a copy of todos with `draft` renamed `entry` reads the saved state:
    `keep-fresh.txt` (no todos, the notice shown, the app takes typing under it, the notice
    gone within 8 s); stderr `model not kept: InvalidJson("Missing field: entry")`;
  - an app without `keep` (the windows example, plain flavor) with a model file present:
    `model not kept: no keep` at the start, `model not saved: no keep` at `dev save`, the
    model file deleted and no `model` record;
  - `keep_init.roc`: `init!`'s task on the kept model (above);
  - TodoMVC (the D4a gate on the desktop): a copy of `examples/blitz/todomvc` with
    `keep`, built by boink on `ops_keep`: `keep-todomvc-save.txt` (a todo added, one toggled,
    the Active filter, a draft) and `keep-todomvc-load.txt` (4 todos, 3 left, the filter, the
    draft, the debug check over the template's holes on the loaded model);
  - the loop (D4c's gate): `tests/blitz/dev/run.sh --selftest-keep`, then again with
    `--quit-file`: on a copy of todos, build 1 types 3 todos and sizes the window 500x400;
    a class edit (`p-4` to `p-3` in `column`) gives build 2 with the 3 todos and the window at
    500x400 (`model kept (N bytes)`, `window main restored at 500x400`); renaming `draft` to
    `entry` gives build 3 with no todos, the `model not kept` line and the notice. Each app
    runs a harness script that the test rewrites before each edit, and must end with exit 0
    (every expectation held, the state written).
  - in a real window (CI `blitz-dev-window`, `scripts/blitz.sh dev --window` after the
    level-1 loop; `keep_window`): todos with 3 todos from its arguments and a state asking for
    420x500 gets SIGTERM after its first frame (the window loop's turn writes the model and
    the state); the next run, without arguments, opens as "Todos (3)" at 420x500 (fresh it
    would be "Todos (0)"); the `entry` copy opens as "Todos (0)" with `model not kept`, the
    notice shown and removed by the loop's wakeup after 4 s, and closes itself;
  - Every run is under `--boink-check`: the render law after each step and the exit checks (no
    live Roc allocation after the engine's deinit, the engine's heap at 0), so the keep path
    frees what it allocates (the save's `Str`, the load's text, the `Err` payloads, the
    dropped fresh or loaded model). The allocation gate is unchanged: the load runs before the
    first update is measured and the save after the last.
  - Unit tests: `dev::tests::state_round_trip` (the `model` record), `blitzview::tests::
    dev_notice` (every window, one opened later, the canon unchanged, next to the overlay).
- **Apps without `keep`.** The plain and `ops` flavors build and run as before (the m0, ui
  and sets suites, the level-1 loop on the windows example: `model not saved: no keep` is the
  only new line).
- **SDK.** `scripts/package-blitz.sh` ships the three flavors (`scripts/blitz.sh flavors`);
  `smoke` builds the SDK's todos with `bin/boink-build` (the `keep` flavor) and runs
  `keep-save.txt` and `keep-load.txt` on it: `model kept (170 bytes)`.
- **CI** (`CI_TIMEOUT=900`, the desktop steps one at a time, on a tree with the boink
  session's uncommitted W4 edits to `hostlib/engine`): blitz-test 344 s (ui 47 of 47, sets,
  the allocs mutant, dev with the keep cases and both `--selftest-keep` runs), blitz-window
  9 s, blitz-windows 6 s, blitz-dev-window 28 s (with `keep_window`), blitz-a11y 22 s,
  blitz-cross 61 s (4 targets), blitz-release-smoke 161 s: all pass.
- **Deviations.** (1) A model file whose length differs from the state's `model N` is
  refused with that reason (an integrity check the doc does not ask for); a model file with
  no `model` record is still loaded. (2) The model file is not deleted after a load: when the
  next app is killed before it saves, the build after it loads the same (older) model again,
  as it restores the same window places; a save that cannot save deletes it. (3) The engine
  calls back into Rust at the start (`boink_host_kept_model`) instead of the host calling
  `roc_init` itself: the engine owns the model and the start. (4) `save` uses
  `Json.to_str_try` (above). (5) In a real window the model changes only through the app's
  arguments (nothing may inject input there), so the window check uses them, not typing.

### Q0, D4c-1 and Q3e: parts in an svg, crashing keep calls, a11y in a worktree (2026-11-23)

Three blitz-host items, in this order; none needs a Blitz patch.

- **Q0: a part cloned into an `svg` is SVG.** Root cause: the applier parsed each
  template's HTML once per document into a detached `<template>` (html5ever's fragment
  algorithm with an HTML context), whatever element the part was cloned into. A part whose
  insertion parent is an `svg` (an `each` item, a `switch` or `show` branch, a task branch,
  a component: every part arrives as a CLONE op) got HTML elements; the DOM looked right
  (the canon has no namespaces), but Blitz renders an inline `svg` from a snapshot of its
  subtree for usvg (`svg_source`, with `xmlns` per element), and usvg skips elements in
  the XHTML namespace: 0 pixels. The render law also failed for a `foreignObject` part
  (HTML context lowercases it to `foreignobject`). The web was right already: `runtime.js`
  builds each part in the namespace of its parent (`childNs`, `fragOf`).
  - **Fix** (`blitzview.rs`): CLONE looks at its insertion parent (`before`'s parent, or the
    main `<body>`) and takes the namespace a child of it gets (`Ns::child_of`, the same
    rule as `childNs`: SVG inside SVG except in `foreignObject`, `desc` and `title`;
    MathML inside MathML except in `mi`, `mo`, `mn`, `ms` and `mtext`; HTML otherwise). The
    fragment is parsed with a detached context element of that namespace (`svg`, `math`,
    or `<template>` for HTML as before), so html5ever's fragment algorithm does the rest:
    SVG names and attributes in their case (`foreignObject`, `viewBox`), HTML again inside
    an integration point. (Since XS1d no parser is involved: the host's reader,
    `fragment.rs`, builds the part in that namespace with the names as the view writes them,
    folded to lowercase on HTML elements, as `runtime.js` does.) One prototype per (template,
    namespace) per document
    (`BlitzView::protos` keyed by both); a template id sent again drops the prototypes of
    every namespace. No Blitz change: inserting SVG nodes into an inline `svg` already
    rebuilds its snapshot (damage.rs). Patch rule: not a Blitz question.
  - **Tests.** `tests/blitz/queue/svg.scm` on `svg.roc` (L3: `Html.el("svg", ...)`): a
    static svg, an `each` of `path` in an svg (2 squares, then 2 more added after the
    mount), the one-svg-per-item workaround, a `switch` branch in an svg (rect, circle,
    rect), a `show` of a `foreignObject` in an svg with HTML in it and a part cloned into
    it later, and MathML (`mi` in `math`, HTML in `mi`); `expect ink` per shape, `expect
    ns` (new, `uiscript.rs`: the element's namespace) and the law. `queue/svg_tpl.txt` on
    `svg_tpl/` (the feldera-agentic-client repro as a template built by boink on the `ops`
    flavor, plus an `{#if}` branch and a `foreignObject` in an svg). Both fail before the
    fix (19 and 12 FAIL lines: namespaces, 0 ink for the each and the branch, the law on
    `foreignobject`) and pass after it (`each` ink 800, then 1000; `switch` 800 / 332).
    Unit test `blitzview::tests::parts_take_the_parents_namespace` (one template SVG in an
    svg and HTML in a div, the parse count, the canon's `foreignObject`, a re-sent id).
  - **The app** (feldera-agentic-client's fnb) can drop its one-`svg`-per-item workaround.
- **D4c-1: a crash in `keep.save` or `keep.load` does not end the app.** Root cause:
  `engine::keep_save` and `keep_load` called `roc_keep_save` and `roc_keep_load` on the
  main stack, where `roc_crashed` is fatal (exit 3) and a stack overflow is a SIGSEGV.
  - **Fix.** `boink_sched::sched::run_alone(cfg, f)`: one call on a fiber stack of its own,
    from the main stack and back, with or without a scheduler; not a task (no scheduler
    state, no turn: no other task runs during it; it must not wait). The guard and the
    abandon hook are the tasks' own: `roc_crashed` on the fiber, the canary and a guard hit
    switch back with the reason, the dead frames are reset, never resumed (as an abandoned
    task's, R14), and the stack is unmapped. The engine's `keep_call` runs both keep calls
    through it with the task stack size (`BOINK_TASK_STACK_MB`, 8 MiB); only the Roc call
    runs on the fiber, the copy-out of its `Str` and the frees on the main stack. A crash
    is `Err("crashed (<message>)")` (`stack overflow` for a guard hit or the canary), so
    the existing paths do the rest: `[host] dev: model not saved: crashed (...)` (the
    state file is still written, with no `model` record and no model file, and the app
    goes on or exits 0), `[host] dev: model not kept: crashed (...)` (a fresh start and the
    notice). A call that never got a stack gives its argument references back.
  - **Memory.** What the dead frames held leaks: the arguments' references (the model's
    extra reference for a save, the text and `fresh`'s extra reference for a load) and what
    the call had allocated, unless the call dropped them before it crashed. Measured on
    `keep_crash.roc`: a `crash` in `save` leaks 0 Roc allocations, a `crash` in `load` 0, a
    load that overflows its stack 1 (Roc releases a dead argument before the next call;
    the deep recursion held the parsed model). The engine's heap is 0 after its deinit in
    every case (`exit-heap 0`, the default, holds). The exit checks treat a crashed keep
    call as an abandoned task: `engine::keep_abandoned()` joins `tasks::abandoned()` in the
    window loop, `--boink-run` and `--boink-script`; `--boink-ui` prints `live Roc allocations
    after deinit: the leak of N crashed keep call(s) allowed` (the count to stderr, as it
    differs between builds) and fails on a leak only when no keep call crashed.
  - **Tests** (`scripts/blitz.sh dev`, `keep_test` case 6; `tests/blitz/dev/
    keep_crash.roc`, whose model's `boom` picks what fails): `keep-crash-save.txt` (save
    crashes at `dev save`: the line, a state file without a model, the app takes a click
    after it, exit 0); `keep-crash-arm-load.txt` then `keep-crash-load.txt` (load crashes:
    the line, count 0, the notice shown and removed, a click under it, exit 0); the same
    with `keep-crash-arm-overflow.txt` (`crashed (stack overflow)`). Before the fix the
    three runs end with exit 3, 3 and 139 (SIGSEGV). Unit test `sched::tests::
    run_alone_returns_or_abandons` (a return, a crash, a guard hit and the canary, without
    and with a scheduler whose parked task is untouched and runs on afterwards).
- **Q3e: the a11y step in a worktree.** Root cause: `tests/dvui/a11y/private-session.sh`
  put the private bus socket in `WORK_DIR/run` (and the AT-SPI launcher, whose runtime
  directory that was, its own socket in `WORK_DIR/run/at-spi/`); a Unix socket path has at
  most 107 bytes, so the helper refused a work directory over 80 bytes.
  - **Fix.** A new `mktemp -d "$XDG_RUNTIME_DIR/boink-a11y.XXXXXX"` of the real user (mode
    0700) is the runtime directory of the private bus and what it starts (the launcher puts
    `at-spi/bus_N` there); COMMAND keeps `WORK_DIR/run`. It holds the sockets only (after a
    run: an empty `at-spi` directory, listed in `WORK_DIR/sockets.txt`), has no `bus`
    socket (so no fallback reaches the user's session bus) and is removed on exit and on
    HUP, INT and TERM. Without a usable runtime directory the old layout and the 80-byte
    limit remain. Every other guarantee is unchanged: `env -i`, the private HOME and XDG
    directories, `GSETTINGS_BACKEND=memory`, the bus config with the launcher as its only
    service, the dconf check. dbus-daemon's abstract sockets were not used: the launcher
    makes a path socket in the runtime directory anyway.
  - **Test.** `blitz-a11y` and `dvui-test-window` from a git worktree under `.tmp/`
    whose path has 128 bytes (`git worktree add --detach`, `tools/` symlinked, the changed
    files copied in; the helper's work directories have 150 and 148 bytes): both pass, with
    a fresh Blitz checkout and host build in the worktree; no `boink-a11y.*` directory is left
    afterwards. Before the fix the helper refuses such a directory (`FAIL: the work
    directory ... is too long for the bus socket (at most 80 bytes)`, exit 1).
- **CI** (`CI_TIMEOUT=900`, one step at a time, on a tree with the boink session's
  uncommitted W4b edits to `zig/boink`): blitz-test 320 s (ui 49 of 49 with `queue/svg`
  and `queue/svg_tpl`, dev with the keep-crash cases), blitz-window 8 s, blitz-windows
  5 s, blitz-dev-window 26 s, blitz-a11y 21 s, blitz-cross 64 s (4 targets),
  blitz-release-smoke 184 s, dvui-test-window 227 s: all pass.

### Q2e to Q3c: effects on outlines, body overflow, one-axis clip, focus (2026-11-23)

Desktop work queue items Q2e, Q2f, Q2g, Q2h, Q3a, Q3b and Q3c, in that order, each checked
against the patch rule first. Five Blitz patches (0028–0032, patches README), three test apps
(`tests/blitz/queue/effects.roc`, `body.roc`, `focus.roc`) with their scripts and two pixel
goldens, 21 Blitz tests, one host change (`ui.rs`).

| Item | Spec | Blitz before | Decision |
|---|---|---|---|
| Q2e | CSS Color 4 `opacity` (the element rendered offscreen, blended as a whole); [CSS Masking 1](https://drafts.csswg.org/css-masking-1/) §1.1: clipping removes "any content, background, borders, text decoration, outline and visible scrolling mechanism of the element ... and those of its descendants"; §2: "the element and its descendants are drawn on a temporary canvas", then "filter effects, clipping, masking and opacity" | outline and outer shadow drawn before those layers | bug: 0028 |
| Q2f | [CSS Overflow 3](https://drafts.csswg.org/css-overflow-3/#overflow-propagation) §3.1.4: "UAs must apply the overflow values set on the root element to the viewport ... user agents must instead apply the overflow values of the first such [body] child ... The element from which the value is propagated must then have a used overflow value of visible" | neither applied | missing feature: 0029 |
| Q2g | CSS Masking 1 §1.1 (above: clipping applies to descendants); `clip` "applies only to absolutely positioned elements" (Appendix A); WPT reftest `css-masking/clip/clip-fixed-pos-transform-descendant-001.html` expects a fixed descendant clipped by `clip`; `clip-no-stacking-context.html`: `clip` makes no stacking context | `clip-path` clips fixed descendants (it is a stacking context, which adopts them since 0019): correct. `clip` on a box without z-index clips neither a fixed nor a z-indexed descendant (probe: the WPT case paints its red box) | `clip-path`: Blitz stands. `clip`: a bug, not patched (large, below) |
| Q2h | CSS Overflow 3 §3.1: `overflow-x` is "the handling of overflow in the horizontal axis"; `visible` computes to `auto` only "if the other axis specifies a scrollable value" | both axes clipped | bug: 0030 |
| Q3a | [HTML focusing steps](https://html.spec.whatwg.org/multipage/interaction.html#focusing-steps): "If new focus target is not a focusable area ... If new focus target is null: ... return"; a [focusable area](https://html.spec.whatwg.org/multipage/interaction.html#focusable-area) is "not actually disabled", with a non-null `tabindex` or focusable by default; `focus()` runs the focusing steps | `set_focus_to` checked nothing; one flag meant "in the Tab order" | bug: 0031 |
| Q3b | HTML [update the rendering](https://html.spec.whatwg.org/multipage/webappapis.html#focus-fixup-rule): "if the focused area of doc is not a focusable area, then run the focusing steps for doc's viewport ... It might also happen to an input element when the element gets disabled. This will usually fire blur events, and possibly change events" | the focus stayed | missing feature: 0032 |
| Q3c | (test coverage) | — | no patch; checks re-run |

- **Q2e (0028).** Root cause: `render_element` drew the outline and the outer box shadow before
  pushing the clip-path, mask and opacity/filter layers (the CSS `clip` and blend layers
  already wrapped them). They are now drawn first inside the opacity/filter layer, whose
  bounds grow by `outset_ink_rect` (outline width; each shadow's offset, spread, 3 σ of blur).
  With a `backdrop-filter` the layer stays the border box, so that box's outline and shadow
  stay outside it (inside the clip path and mask). Size: code +45 −8, test +84.
- **Q2f (0029).** Root cause: no notion of used overflow; every reader took the computed
  `overflow`, and the viewport's scroll range ignored it. `Node::propagates_overflow_to_viewport`
  and `Node::used_overflow` (`visible` for the propagating element), read by the clip rule of
  painting and hit testing, paint layer roots, scroll ranges, scrollbars, `is_scroll_container`,
  touch panning and Taffy (a style flag); `BaseDocument::viewport_overflow` limits the
  viewport's scroll range (`hidden`: by program only; `clip`: none). Size: code +146 −26,
  test +105. Limit: a change of the root's `overflow` alone does not damage the body's layout.
- **Q2g (not patched; options).** Root cause: `clip` is an effect layer around what its box
  paints, and an element with `clip` and no z-index is no stacking context, so the boxes an
  ancestor stacking context paints (fixed descendants: containing block the viewport;
  z-indexed descendants) are outside the layer. Options: (a) make `clip` a node of 0025/0026's
  clip chain: `next_clip` would also stop at a `clip` box, and for a fixed box at the
  absolutely positioned ancestors with `clip` it passes in the DOM between it and its
  containing block (only those can carry `clip`); `ClipStack` needs a second key per box (a
  box can have both an overflow clip and `clip`), the box's own painting keeps its layer, and
  hit testing (`HitClips`) gains the `clip` rectangle (Blitz does not hit-test `clip` at all
  today): about 150–200 lines of code plus about 100 of tests, in the highest-risk code of the
  series (0025, 0026). (b) Make `clip` a stacking context so its layer adopts those boxes:
  contradicts `clip-no-stacking-context.html` (z-order changes): rejected. (c) Leave it: `clip`
  is deprecated (Masking 1: "Authors are encouraged to use the clip-path property instead"),
  and no app here uses it. Recommended: (c) until an app needs it, then (a). Recorded in the
  patches README, "Not patched".
- **Q2h (0030).** Root cause: `add_clip_node` used the rounded padding box whatever the axes.
  A box that clips on one axis now gets its padding box grown by 1e7 px along the other, not
  rounded. Size: code +10, test +65.
- **Q3a (0031).** Root cause: Blitz's `is_focussable` meant "sequentially focusable", and
  `set_focus_to` (the path of `Ctx.focus!`, AccessKit's Focus action, `focus()` in
  blitz-vibey-script) checked nothing. `ElementData::is_focusable_area` beside it;
  `set_focus_to` returns false and changes nothing for a non-focusable target; the AccessKit
  Focus action follows focusable areas (a `tabindex="-1"` dialog box now offers it). Tab and
  click focusing unchanged (which elements a click focuses is the user agent's in HTML). Host:
  `ui.rs` already went through `set_focus_to`; `Ctx.focus!` has no reply on either platform
  (`focus()` returns nothing), so a refusal is silent, and no events are sent. Size: code
  +63 −25, test +77.
- **Q3b (0032 and the host).** Root cause: nothing re-checked the focused node when its
  focusability changed (only removal cleared the focus). `BaseDocument::run_focus_fixup`, run
  by `DocumentMutator::flush`, clears the focus of a node that is no longer a focusable area
  (`change` for an edited field, `blur`, `focusout`). The host change: `ui::run` dispatches
  what Blitz queued while the ops of an event were applied (`flush_queued_events`) after the
  events already queued (a browser fires the fixup's events at its next rendering update, after
  the current task's), also after a task's write; before, they waited for the window's next
  input event. Size: code +22, test +95; host +30.
- **Q3c.** `scripts/blitz.sh` touches the unpacked crate now; anyrender's `series` without
  0002, then empty: the crate was unpacked again and recompiled each time, and the host failed
  to build (without 0002 `window_gpu_counts`; without both also `VelloSharedContext`,
  `with_shared_context`). The README's claims stand; it records the run.
- **Tests and remove-the-patch checks** (2026-11-23; each patch's code reverted as a temporary
  last patch, its Blitz tests kept, host rebuilt): `queue/effects` (golden `effects.png`): 8,052
  pixels differ without 0028, 6,000 without 0030. `queue/body` (golden `body.png`, hits below
  the body): without 0029 `#tall` hits nothing and 19,361 pixels differ (its wheel line is a
  guard: the body's own `hidden` also stopped that wheel). `queue/focus`: without 0032 the
  disabled field keeps the focus and no `blur` reaches the app; without 0031–0032 also
  `Ctx.focus!` focuses the disabled button and field; with the host's `flush_queued_events`
  calls removed the `blur` does not arrive with the update (the script sends only the key's
  down). The other queue scripts, `m5/ui-dialog` and `m3/tabbing` pass in those runs. Blitz
  tests: `outset_effects` 5 (4 fail without 0028), `overflow_propagation` 5 (3), `one_axis_clip`
  3 (2), `focusable_area` 3 (2), `focus_fixup` 5 (4); the others guard.
- **Upstream checks** (patches README): blitz-tests 445 passed, the same 2 failed
  (`inline_svg_restyle`); blitz-dom 131 passed, the same 1 failed; blitz-paint 12 passed;
  `cargo check` of the README's crates with no new warnings.
- **CI** (`CI_TIMEOUT=900`, one step at a time): blitz-test 283 s (ui 52 of 52 with
  `queue/effects`, `queue/body`, `queue/focus`), blitz-window 7 s, blitz-windows 6 s
  (1 device for 3 windows, 3 with `BOINK_SHARED_GPU=0`), blitz-dev-window 23 s, blitz-a11y
  16 s, blitz-cross 88 s (4 targets), blitz-release-smoke 122 s: all pass. `packages/ui`
  is unchanged, so `e2e-web` was not run.
- **Deviations.** Q2g stopped at the analysis (large; options above). In the harness the
  `change` before the fixup's `blur` in `queue/focus` is Enter's (it commits the value); the
  fixup's own `change` is covered by the Blitz test. Found on the way: the session was
  restarted mid-work and the restart left the Blitz dev branch's last commit object and two
  source files empty; the branch was reset to the last good commit and 0032 made again (the
  same change, its tests rerun).
- **Follow-ups.** (1) Q2g option (a) if an app needs `clip`. (2) Focusability ignores "being
  rendered" and `inert` (0031 limits); `autofocus` and click focusing still use the Tab-order
  flag (Blitz's choice for clicks; HTML's `autofocus` takes any focusable area). (3) 0028: with
  a `backdrop-filter` the outline and shadow stay outside the opacity; an element whose shadow
  alone is in view is culled. (4) 0029: damage when only the root's `overflow` changes; no
  viewport scrollbars. (5) Clip-path hit testing (Masking 1: "Clipping does affect hit
  testing") is not done by Blitz.

### Q4 and Q6: accent-color, Wayland window creation (2026-11-23)

Desktop work queue items Q4 and Q6, in that order, each checked against the patch rule first.
One new carried series (`platforms/blitz/patches/stylo`, one patch, with its README), one
Blitz patch (0033), one test app (`tests/blitz/queue/accent.roc`) with its script and pixel
golden, 6 Blitz tests, `m3/todos-look`'s two goldens blessed again. Q6: measured, no change.

| Item | Spec | Before | Decision |
|---|---|---|---|
| Q4 | [CSS UI 4](https://drafts.csswg.org/css-ui-4/#widget-accent) §7.1: `accent-color: auto \| <color>`, applies to all elements, inherited, computed "the keyword auto or a computed color", animation "by computed value type"; "`<color>` Specifies the color to be used as the accent color"; "The UA should use the specified accent-color to draw whichever parts of the element's control(s) would have otherwise been styled with an accent color"; "`auto` Represents a UA-chosen color" | Stylo built the property for Gecko only (`longhands.toml`: `engine = "gecko"`), so it was dropped at parse time; blitz-paint's checkbox and radio took the accent from `color` (a TODO) | missing feature: Stylo 0001 and Blitz 0033. Blitz's choices stand: `auto` is `color`, which parts carry the accent, the disabled gray |
| Q6 | (no spec: performance) | 31–38 ms per Wayland window launched normally; 190–232 ms from a snap-confined caller | sctk-adwaita's queries per window are its choice (the answers can change while an app runs): not patched; nothing sound in the host |

- **Q4, Stylo (0001).** How Blitz pins Stylo: crates.io, `style = { version = "0.24.0", package
  = "stylo" }` in Blitz's workspace (the host's lock: `stylo 0.24.0`); so the series is a
  `patched_crate` like anyrender and accesskit: `stylo()` in `scripts/blitz.sh` (run by `sources`)
  unpacks `stylo 0.24.0` (SHA-256 checked) into `.tmp/blitz/stylo-src/stylo` and applies
  `series`; the host's `[patch.crates-io]` has `stylo` (the lock loses its registry source
  line, as for the other two). The patch drops `engine = "gecko"` from `[accent-color]` and
  adds `servo_restyle_damage = "repaint"` (as `caret-color`; the default would rebuild the
  box). The type (`ColorOrAuto`), computed value and animation are the ones Stylo already had
  for Gecko, so nothing else was needed. Size: +1 −1.
- **Q4, Blitz (0033).** `draw_input` takes the accent from `accent-color` resolved against
  `color` (`currentcolor`), `color` for `auto`. Blitz paints no other accented control (no
  native range, progress or meter; `packages/ui`'s slider is CSS of its own). 0033 needs the
  Stylo patch to compile (`InheritedUI::accent_color`). Size: code +9 −2, test +86.
- **Tests and remove-the-patch checks** (2026-11-23). `queue/accent` (app
  `queue/accent.roc`, golden `queue/goldens/accent.png`): rows `auto`, on the input,
  inherited, `currentcolor`, Tailwind's `accent-primary` (the whole of
  `examples/blitz/todos_l3/tw.css`, which generates `.accent-primary { accent-color:
  var(--boink-primary) }`), disabled; each a checked checkbox, a checked radio and an unchecked
  checkbox; four `expect css` lines read the computed `accent-color`. Without 0033 (Stylo
  patched): 2,892 pixels differ. Without both: also the `expect css` lines fail
  (`accent-color` reads ""). 0033 without the Stylo patch: the host does not compile.
  `m3/todos-look` (examples/blitz/todos_l3/todos.roc puts `accent-primary` on its checkboxes): its
  goldens passed within tolerance before and after; blessed again so that they show the done
  item's checkbox in the theme's primary blue (before: the text colour). Blitz tests
  `accent_color` 6 (3 fail without 0033; 3 guard `auto`, `currentcolor`, disabled).
- **Upstream checks.** Stylo: `cargo test --lib` of the patched crate 8 passed. Blitz (dev
  checkout, Stylo patched in with `--config patch.crates-io.stylo.path=...`): blitz-tests 451
  passed, the same 2 failed (`inline_svg_restyle`); blitz-dom (`--no-default-features
  --features svg,woff,accessibility`) 131 passed, the same 1 failed; blitz-paint 12 passed;
  `cargo check` of blitz-dom (`writing-mode,resolve-stats`), blitz-paint, blitz-shell,
  dioxus-native-dom, blitz-vibey-script: no code warnings.
- **The `text-primary` workaround** (patches README, "Not patched", now removed): no file in
  this repository puts `text-primary` next to `accent-primary`. The places that use an accent:
  `examples/blitz/todos_l3/todos.roc` (`accent-primary` alone, so its checkboxes were painted in the
  text colour until now: fixed by Q4 without a change), and the DVUI examples
  (`examples/dvui/tailwind/todos.roc`, `todos.html`), which DVUI paints with its own
  `accent-color` support. `packages/ui` uses no `accent-color` (its slider and options use
  `--ui-accent` backgrounds). Nothing to drop here; an app outside this repository
  (feldera-agentic-client) may have the workaround. Older notes that call `accent-color`
  "not patchable" (section 3's table, M3 notes) are superseded by this entry.
- **Q6, measured.** The windows example (`BOINK_LOG_TIMING=1`, five runs each, medians; the
  "created" figure is `create_window`, which on Wayland waits for the first configure, where
  winit makes the sctk-adwaita frame):

  | Launch | 1 window: created / first frame | 3 windows: created each / last first frame |
  |---|---|---|
  | Wayland, normal (its own systemd scope) | 32 ms (31–37) / 186 ms (163–194) | 29–38 ms / 339 ms (330–356) |
  | Wayland, from a snap-confined caller | 228 ms (194–231) / 358 ms (317–379) | 189–232 ms / 880 ms (831–947) |
  | X11 (no `WAYLAND_DISPLAY`), normal | 3 ms (2–4) / 167 ms (124–189) | 1–3 ms / 255 ms (167–258) |
  | X11, from a snap-confined caller | — | 1–5 ms / 261 ms (227–277) |

  Per Wayland window sctk-adwaita runs four programs (strace, which slows them): `dbus-send`
  (the portal's `color-scheme`, 100 ms reply timeout; skipped when the window has a preferred
  theme), `gsettings get org.gnome.desktop.wm.preferences titlebar-font` (10 ms), `fc-match`
  for that font's file (26–32 ms) and `dbus-send` (`button-layout`, 100 ms timeout). They
  repeat for every window (`AdwaitaFrame::new`: `TitleText::new`, `get_button_layout_config`;
  winit's `FrameConfig::auto()`). A `dbus-send` to the portal takes 5–10 ms from a normal
  process but 110–130 ms from a process in a `snap.*` cgroup: xdg-desktop-portal looks up the
  caller's snap before answering. Both queries then time out (each costs the full 100 ms,
  `XDG Settings Portal did not return response in time`), and the decorations fall back to the
  light theme and the default buttons. Reproduced in a capped scope named
  `snap.code.boink-q6-*` (`systemd-run --unit=`). The earlier 165–200 ms (M7) were most likely
  runs started from VS Code's snap terminal (this session's shell is in its `snap.code` scope). An app a user starts from
  a desktop launcher or a terminal pays about 30 ms per window.
- **Q6, decision.** Patch rule: no defect. sctk-adwaita queries the colour scheme, the button
  layout and the title font per frame; all three can change while an app runs (the user
  switches to dark mode, the button layout or the font), so asking again for a new window
  answers a question whose answer can change; the 100 ms timeout and the subprocesses are its
  choices. The host: winit offers no option for the button layout or the font (no
  `csd-adwaita` setting for them; `csd-adwaita-notitle` would lose the title); a preferred
  theme (`WindowAttributes::with_theme`) skips one query, but the host would have to read the
  portal itself first (as slow from a snap), and it would fix the theme per process. Not done;
  recorded with the follow-up below. X11 is unaffected (no sctk-adwaita); nothing was changed,
  so it is unchanged.
- **CI** (`CI_TIMEOUT=900`, one step at a time): blitz-test 344 s (ui 53 of 53 with `queue/accent`),
  blitz-window 9 s, blitz-windows 6 s, blitz-dev-window 27 s, blitz-a11y 19 s,
  blitz-cross 210 s (4 targets: the Stylo series builds for macOS, Windows and arm64
  Linux), blitz-release-smoke 182 s: all pass. `packages/ui` is unchanged, so `e2e-web` was
  not run.
- **Deviations.** Q4: the unchecked checkbox's border also takes the accent (Blitz's choice of
  which parts are accented, kept). Q6: no before/after pair, as nothing changed; the table
  above gives the numbers of the same build in the two launch contexts.
- **Follow-ups.** (1) CSS UI 4 §7.1 "The UA must maintain contrast for legibility of the
  control": Blitz's tick stays white on a light `accent-color` (Chromium switches it to dark);
  a bug against a "must", small, in `draw_checkbox`. (2) On Wayland the host never learns the
  system colour scheme: winit-wayland reports no theme and sends no `ThemeChanged`, so
  `prefers-color-scheme` is always `light` there (X11 follows the system). A missing feature
  (Media Queries 5); the host could read the portal's `color-scheme` once and follow its
  `SettingChanged` signal, then pass the theme to each window, which also saves sctk-adwaita's
  colour-scheme query (the button-layout one stays). (3) A note for measuring: time windows
  from a process outside the VS Code snap (any capped `systemd-run` scope is), or the portal
  adds about 200 ms per Wayland window.

### Q4a and Q6a: contrast over the accent, the system colour scheme (2026-11-23)

Desktop work queue items Q4a and Q6a, each checked against the patch rule first. One Blitz
patch (0034); the host's portal reader (`portal.rs`, new) and its use in `window.rs`; tests:
4 Blitz tests, two rows of `queue/accent` (pixel golden), `queue/scheme` (harness, pixel
golden), `tests/blitz/theme` (real windows, a fake portal), 4 host unit tests.

| Item | Spec | Before | Decision |
|---|---|---|---|
| Q4a | [CSS UI 4](https://drafts.csswg.org/css-ui-4/#widget-accent) §7.1: "The UA must maintain contrast for legibility of the control, and in order to do so may adjust the luminance or brightness of the color or make color substitutions in other parts of the control (e.g. switching an overlaid glyph from using color to using background-color)" | The tick of a checked checkbox and the gap of a checked radio button were always white: on `#ffeb3b` the contrast is 1.2 and the checked state is hard to see | a bug against a "must": Blitz 0034. How to keep the contrast is the UA's choice (the spec lists options); we take Chromium's rule, as the queue item asked |
| Q6a | [Media Queries 5](https://drafts.csswg.org/mediaqueries-5/#prefers-color-scheme) `prefers-color-scheme` "is used to detect if the user has requested the system use a light or dark color theme"; `light` "Indicates that user has expressed the preference for a page that has a light theme, or has not expressed an active preference". The [XDG Settings portal](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.Settings.html): `org.freedesktop.appearance` `color-scheme` (u) "0: No preference, 1: Prefer dark appearance, 2: Prefer light appearance. Unknown values should be treated as 0 (no preference)"; `ReadOne` "added in version 2", `Read` "Deprecated"; signal `SettingChanged (namespace s, key s, value v)` | Always `light` on Linux: winit 0.31 reports no theme and sends no `ThemeChanged` on Wayland or on X11 (both `system_theme()` and X11's `Window::theme()` return `None`; Wayland's `theme()` is only the theme the app set) | missing feature: the host reads the portal; not a library patch (winit has no source for it). No preference is `light`, as the spec says |

- **Root causes.** Q4a: `draw_checkbox` strokes the tick with `Color::WHITE`, and
  `draw_radio_button` fills the gap with it, whatever the accent (0033 made the accent
  `accent-color`, so a light accent became possible from CSS). Q6a: on Linux winit has no
  source for the system colour scheme. sctk-adwaita asks the portal (with `dbus-send`) only
  for its own decorations, and winit does not pass that answer on. The Q4/Q6 entry above says
  X11 "follows the system": that is wrong. winit-x11 0.31 also reports no theme, and Q6a fixes
  both.
- **Q4a, Blitz (0034).** `on_accent_color(accent)`: white, unless white's WCAG 2 contrast
  ratio with the accent is under 3 (`kMinimumVisibleContrastRatio`) and black's is higher. That
  is Chromium's rule: `ThemePainterDefault` `CalculateColorSchemeForAccentColor`, for checked,
  enabled checkboxes and radio buttons, flips the part drawn next to the accent to its dark
  colour; we use black. It is used for the tick and the radio gap. A disabled control keeps
  Blitz's gray and white (Chromium skips disabled ones too). Size: code +37 −4, tests +49.
  Every accent of the earlier rows (red, green, purple, Tailwind's primary blue, black) has a
  contrast of 3 or more with white, so their pixels are unchanged.
- **Q6a, host.** `portal.rs` (Linux and the BSDs, as accesskit_unix; elsewhere `window.rs`
  has a stub and winit's theme stays). A thread (`boink-portal`) makes a zbus blocking
  connection to the session bus. zbus 5.19 is the copy accesskit_unix already brings: same
  version, `async-io`, plus the `blocking-api` feature, which adds no crate. The lock gains
  only the host's own `zbus` line. The thread subscribes to `SettingChanged` with `arg0 =
  org.freedesktop.appearance` first, then calls `ReadOne` once (or `Read` on a version 1
  portal, whose value has one more variant around it), then follows the signal. `window::run`
  starts the thread first. `can_create_surfaces` then waits for the first answer, at most until
  200 ms after the start (`SCHEME_WAIT`). Measured: the wait is 0 ms on a normal launch (the
  portal answers 3-10 ms after the start, while the engine still starts), and 17-30 ms from a
  snap-confined caller (the answer comes at about 120 ms). A later answer is applied as a change.
  - Each window is created `with_theme(Some(Light|Dark))`. On Wayland that is the decorations'
    theme, and sctk-adwaita then skips its `dbus-send` for the colour scheme. On X11 it sets
    `_GTK_THEME_VARIANT`, as GTK apps do. Each document gets `ColorScheme::Dark|Light`.
  - On `SettingChanged`, the loop turn sets the scheme on every window document (marked dirty,
    so it repaints) and calls `set_theme` on every OS window. Child windows still take their
    parent's scheme (blitzview), which is the same one.
  - The existing `ThemeChanged` path (macOS, Windows) and `window.theme()` are unchanged and
    used when the portal has not answered.
  - No bus, no portal, an error or `BOINK_PORTAL=0`: no answer, and the app behaves as before.
  - Size: `portal.rs` 252 lines (49 of them unit tests). `window.rs` +104 −2. `Cargo.toml`
    +6, `lib.rs` +6 −1.
  - New option `--boink-screenshot-end PATH`: a screenshot at the end of `--boink-exit-after`,
    used by the real-window check.
- **todos follows the system.** `examples/blitz/todos_l3/todos.roc`'s dark theme was a class only:
  the Theme button set `.dark`. `todos.css` now also declares the dark roles under
  `@media (prefers-color-scheme: dark)` on `:root`, and its Tailwind `dark` variant matches
  that media query too, so `dark:bg-slate-800` follows. Without the class, the theme follows
  the system, and the button still forces dark. `tw.css` was regenerated (pinned Tailwind
  4.3.5, +35 lines, all inside the media query). The headless goldens (`m3/todos-look`,
  `m3/todos`, `queue/accent`, which includes the whole of `tw.css`) are unchanged, since the
  harness's scheme is light.
- **Tests and remove-the-feature checks** (2026-11-23).
  - `queue/accent`: two new rows, `light` (`#ffeb3b`: black tick and gap) and `dark`
    (`#1a237e`: white), and an `expect css` for the light accent. The golden was blessed again
    at 180x312; its first 216 rows are byte-identical to the old golden. Without 0034, 214
    pixels differ. That is under the default allowance of 5 per mille (280 pixels), so the
    golden now allows 1 per mille, and the test fails without the patch (measured).
  - Blitz tests `accent_color`: 4 more; 2 fail without 0034, 2 guard dark, medium (`#2196f3`,
    contrast 3.1) and disabled accents.
  - `queue/scheme` (todos, headless): with the system dark, the column is `rgb(24, 24, 28)`,
    the text `rgb(230, 230, 230)` and the field `dark:bg-slate-800`, with a pixel golden
    `todos-system-dark.png`. Light again, then the button forces dark.
  - Host unit tests (`portal::tests`, 4): values 0, 1, 2 and unknown, the nested variant of
    `Read`, the signal filtered to `color-scheme`, a change applied once and only when it is
    new.
  - `tests/blitz/theme` (`run.sh`, `check.py`; in `scripts/blitz.sh window`, so in CI step
    `blitz-window`): the todos binary in real windows. The private session of
    `tests/dvui/a11y/private-session.sh` is used unchanged; its bus has no real portal, and the
    user's dconf is checked unchanged afterwards. `check.py` (python3-gi) owns
    `org.freedesktop.portal.Desktop` on that bus and answers `ReadOne`/`Read`/`ReadAll` and
    `version`. The six cases are 1 dark, 2 light, 0 light, a version 1 portal dark, a change
    light to dark (an ignored `SettingChanged` for another key first) and no portal light. The
    first and end screenshots' column colour and the host's `colour scheme:` log line are
    checked. In the first three cases, the portal must see exactly one read of `color-scheme`
    (the host's `ReadOne`).
    - Passes on Wayland and on X11 (`WAYLAND_DISPLAY` unset).
    - With `scheme::start()` removed (a mutant build), every portal case fails: all white.
      The portal then sees one `Read` per window, sctk-adwaita's, and no `ReadOne`.
- **Window creation, Q6's numbers again** (the windows example, 3 windows, BOINK_LOG_TIMING,
  3 runs each, `BOINK_PORTAL=0` is the before):

  | Launch | before: created each / first frame | after: created each / first frame |
  |---|---|---|
  | Wayland, normal (capped scope) | 19–23 ms / 232–248 ms | 18–22 ms / 256–263 ms (6 interleaved pairs: 194–472 both, no difference) |
  | Wayland, snap-confined scope (`snap.code.boink-q6a-*`) | 148–196 ms / 628–667 ms | 69–86 ms / 404–430 ms |

  From a snap caller, each window saves one 100 ms timeout: sctk-adwaita's colour-scheme
  query. The button-layout query stays, as Q6 said.
- **Upstream checks** (dev checkout, Stylo patched in): blitz-tests 455 passed, the same 2
  failed (`inline_svg_restyle`); blitz-dom (`--no-default-features --features
  svg,woff,accessibility`) 131 passed, the same 1 failed; blitz-paint 12 passed; `cargo check`
  of blitz-dom (`writing-mode,resolve-stats`), blitz-paint, blitz-shell, dioxus-native-dom,
  blitz-vibey-script: no code warnings.
- **CI** (`CI_TIMEOUT=900`, one step at a time): blitz-test 322 s (ui with `queue/accent`
  and `queue/scheme`, the host's unit tests with `portal::tests`), blitz-window 24 s (the
  todos window, then `tests/blitz/theme`, 6 of 6), blitz-windows 6 s, blitz-dev-window
  26 s, blitz-a11y 25 s, blitz-cross 129 s (4 targets: zbus on arm64 Linux, the stub on
  macOS and Windows), blitz-release-smoke 145 s: all pass. blitz-window failed once in the
  full run on its idle check (11 frames in 3 s, where at most 5 are allowed). The same binary
  then idled at 2 frames in 6 runs, 3 with the portal and 3 with `BOINK_PORTAL=0`, and the step
  passed on a rerun. That points to input on the shared display (the pointer over the todos
  window's hover styles), not to the portal: a portal change would have logged a `colour
  scheme:` line, and none appeared.
- **Deviations.**
  - Q6a reaches X11 too: the item named Wayland, but X11 had the same gap.
  - Q6a needed a change to `examples/blitz/todos.{css,roc}` and `tw.css`. Its dark mode was a
    class only, and nothing in it could follow the system.
  - Reading the real portal from the snap-confined scope, for the timing table above, only
    read it: no setting was changed.
- **Follow-ups.**
  1. (Q4b) CSS UI 4 §7.1: a translucent accent "must first pre-compose it over the Canvas
     system color"; Blitz paints it as is.
  2. A light accent also makes the unchecked checkbox's border faint. Blitz accents that
     border; browsers draw it gray. It is Blitz's choice of accented parts, but its legibility
     falls under the same "must". Decide under the patch rule when an app meets it.
  3. Apps cannot read the scheme in Roc (only CSS sees it). Add a window event or a value if
     an app needs it.
  4. The portal's `accent-color` (`org.freedesktop.appearance`) could feed `accent-color: auto`
     (CSS UI 4: "should match the accent color of the platform"); Blitz's `auto` is `color`
     today.

### Q8: the animation clock, reduced motion, `@starting-style`, animation events (2026-11-23)

Desktop work queue item Q8: steps A0 to A3 of `docs/ANIMATION_DESIGN.md` (section 8; the
decisions of its 8.1 stand). Each item was checked against the patch rule first. One host
fix (A0) and the host's side of A1 and A3; carried patches: Stylo 0002 and 0003, a new series
`platforms/blitz/patches/stylo_atoms` (0001), Blitz 0035–0037 (their READMEs have a note
each).

| Item | Spec | Before | Decision |
|---|---|---|---|
| A0 | none (the host) | `BlitzView::resolve` passed `resolve(0.0)`: every transition and `@keyframes` animation stayed at its first value, and `is_animating()` stayed true, so a window redrew at the frame rate for as long as the element lived | a bug in our host: fixed in the host, no patch |
| A1 | [Media Queries 5](https://drafts.csswg.org/mediaqueries-5/#prefers-reduced-motion) §12.1: `prefers-reduced-motion` "is used to detect if the user has requested the system minimize the amount of non-essential motion it uses"; `no-preference` "Indicates that the user has made no preference known to the system. This keyword value evaluates as false in the boolean context." [XDG Settings portal](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.Settings.html): `org.freedesktop.appearance` `reduced-motion` (u) "Indicates the system's preferred reduced motion setting", "0: No preference", "1: Reduced motion", "Unknown values should be treated as 0 (no preference)" | Not in Servo's media features: `(reduce)` and `(no-preference)` both false, so Tailwind's `motion-safe:` and `motion-reduce:` never applied | missing feature: Stylo 0002 (+ the atom, `stylo_atoms` 0001), Blitz 0035 (the viewport carries the preference); the host reads the portal's key, else GNOME's `org.gnome.desktop.interface enable-animations` through the same portal interface |
| A2 | [CSS Transitions 2](https://drafts.csswg.org/css-transitions-2/#defining-before-change-style) §3.3: "Define starting style for an element as the after-change style with @starting-style rules applied in addition." "If an element does not have a before-change style for a given style change event, the starting style is used instead of the before-change style to compare with the after-change style to start transitions." | The rule parsed only behind a pref Blitz did not set, and the code using the starting style was `cfg(feature = "gecko")` | missing feature: Stylo 0003 (the Servo path), Blitz 0036 (the pref) |
| A3 | [CSS Transitions 2](https://drafts.csswg.org/css-transitions-2/#event-dispatch) §5.1 (the phase table: `transitionrun`, `transitionstart`, `transitionend`, `transitioncancel`; "interval start" = max(min(-start delay, active duration), 0)); [CSS Animations 1](https://drafts.csswg.org/css-animations-1/#events) §5.2 (`animationstart` "occurs at the start of the animation", `animationend` "occurs when the animation finishes", `animationiteration` "at the end of each iteration ... except when an animationend event would fire at the same time", `animationcancel`; "Bubbles: Yes", "Cancelable: No"); [Web Animations 1](https://drafts.csswg.org/web-animations-1/#dom-animatable-getanimations) §6.8 `getAnimations({ subtree })` | No event fired; no query | missing feature: Blitz 0037 |

- **Root causes.** A0: the host's `BlitzView::resolve` hard-coded time 0 (Blitz's own shell
  passes the seconds since its first frame). A1: Servo-mode Stylo lists 15 media features,
  without `prefers-reduced-motion`, and its static atom table has no such atom. A2: Stylo
  resolves the starting style only in its Gecko path. A3: Servo fires these events from its
  script thread; Blitz, which runs Stylo without Servo's script, had nothing in its place.
- **A0, the host clock** (`host/src/anim.rs`, new, 89 lines with a unit test). One clock for
  the whole host, which only moves forward, read by every `resolve` of every document: in a
  window the seconds since its first use (`Instant`); in the harness a virtual clock at 0.
  - The harness: `advance MS` resolves every document at the current time (the style change
    of the steps since the last resolve, such as a click that changed a class, happens then,
    as a window's next frame would), moves the clock, resolves again, then runs the events
    that queued and settles. `wait MS` runs the real loop as before, then advances by MS.
    `expect animating true|false` (any open document's `is_animating`), `expect animations
    SEL N [subtree]` (Blitz's `get_animations`), `motion reduce|no-preference`.
  - The window: `redraw` asks for the next frame while the document animates, as before; with
    the clock moving the animations end and the loop waits again. The idle report gives the
    time of the last frame (`the last N ms after the first`).
- **A1, host.** `portal.rs` reads `org.freedesktop.appearance` `reduced-motion` after the
  colour scheme (before the first answer is given to the window loop), else
  `org.gnome.desktop.interface` `enable-animations` (false: reduce; the GNOME and GTK portal
  backends serve that namespace), and follows `SettingChanged` for both (the subscription
  now takes every namespace and filters; once the portal's own key answered, GNOME's is
  ignored). The window loop sets the preference on every document (`anim::set_reduced_motion`,
  `Blitz::set_reduced_motion`); documents made later take it from `anim`. `set_viewport`
  keeps it (it rebuilt the `Viewport` from the colour scheme only). No portal: no preference,
  as before. macOS and Windows: no source yet (follow-up).
- **A3, host.** The events need nothing shared: the engine and `Html.on` take any event
  name, and the router's default arm records a handler on the event's chain with the
  target's data (`""` for a `div`, the value of a field), what `runtime.js` gives on the web.
  `ui::run_queued_events` runs what a resolve queued: in each loop turn of the window, and in
  the harness's `settle` (so `advance` and the input steps deliver them).
- **Sizes.** Host: `anim.rs` +89, `portal.rs` +143 −2 (54 of them unit tests), `uiscript.rs`
  +80 −1, `window.rs` +43 −4, `blitzview.rs` +35 −5, `ui.rs` +33, `lib.rs` +1, `Cargo.toml`
  +6 −2 (the `stylo_atoms` patch entry). Patches: Stylo 0002 +46 −1, 0003 +19 −9;
  `stylo_atoms` 0001 +1; Blitz 0035 +61 (code +12), 0036 +79 (code +2), 0037 +634 −3 (code
  +464 −3). `scripts/blitz.sh` +41 −6 (the `stylo_atoms` crate, four harness scripts, the
  animation window check).
- **Tests** (`tests/blitz/queue/anim.roc`, one app; its Tailwind CSS `anim_tw.css` is
  Tailwind 4.3.5's output for `anim_tw_in.css`):
  - `queue/anim_clock` (A0's gate): `@keyframes` at 0.5 after 500 ms, the transition at 0.6
    after 500 ms and at 1 after 1.2 s, `expect animating false` when all ended; reversed
    half-way it goes back from 0.6.
  - `queue/anim_motion` (A1): plain `@media` rules and Tailwind's `motion-safe:` and
    `motion-reduce:` in both modes and back.
  - `queue/anim_starting` (A2): plain `@starting-style` and Tailwind v4 `starting:opacity-0`:
    0, 0.5 at 500 ms, 1; again after a re-show.
  - `queue/anim_events` (A3): the app's `animationstart`, `animationend`, `transitionend`,
    `transitioncancel` handlers and a `transitionrun` handler on the parent (bubbling);
    `expect animations` with and without `subtree`.
  - The window (`scripts/blitz.sh window`, CI step `blitz-window`, after the theme
    check): the anim app in a real window for 3 s; the 1 s animation draws frames (160 here,
    a 160 Hz display) and the last frame comes 991 ms after the first; the check wants at
    least 10 frames and the last within 2 s.
  - `tests/blitz/theme`: 4 more cases with the fake portal: `reduced-motion` 1, GNOME's
    `enable-animations` false alone, both (the portal's 0 wins), a `SettingChanged` of
    `reduced-motion` while the app runs; the host's `reduced motion:` log line is checked.
  - Host unit tests: `anim::tests` (the virtual clock), `portal::tests::motion_values`,
    `the_portals_motion_key_wins_over_gnomes`.
  - Blitz tests: `reduced_motion` (3), `starting_style` (4), `animation_events` (8).
- **Remove-the-fix checks** (2026-11-23, each a rebuild of the host):
  - A0, `resolve(0.0)` again (a mutant): `anim_clock`, `anim_starting` and `anim_events`
    fail (#a1 stays 0, #t1 0.2, `animating: true`); in the window 428 frames in 3 s, the last
    3,002 ms after the first, so the window check fails.
  - Stylo 0002's table entry removed: every `anim_motion` line fails (all black).
  - Blitz 0035's device ignoring the viewport (`false`): the `reduce` lines fail.
  - Stylo 0003 out of `series`: every `anim_starting` value is 1. Blitz 0036's pref removed:
    the same. (0036 cannot leave `series` alone: 0037's `all.rs` line has it as context.)
  - Blitz 0037's queueing removed: the `anim_events` log stays empty; 7 of its 8 blitz-tests
    fail. Without 0037 at all, or 0035, the host does not compile (`get_animations`,
    `Viewport::reduced_motion`); without `stylo_atoms` 0001, Stylo 0002 does not.
- **Upstream checks.** Blitz (dev checkout, the Stylo series and `stylo_atoms` patched in):
  blitz-tests 470 passed, the same 2 failed (`inline_svg_restyle`); blitz-dom
  (`--no-default-features --features svg,woff,accessibility`) 131 passed, the same 1 failed;
  blitz-paint 12 passed; `cargo check` of blitz-dom (`writing-mode,resolve-stats`),
  blitz-paint, blitz-shell, dioxus-native-dom, blitz-vibey-script: no warnings. Stylo:
  `cargo test --lib` 8 passed, no new warnings.
- **CI** (`CI_TIMEOUT=900`, one step at a time): blitz-window 52 s (todos idle, the theme
  check with its 4 motion cases, the animation window check), blitz-windows 8 s,
  blitz-dev-window 38 s, blitz-a11y 34 s, blitz-cross 423 s (4 targets): pass.
  blitz-test 691 s: fail, on one line outside this work: `scripted: ctxtask output
  differs` (`tests/dvui/scripted/ctxtask.roc`, no host, an uncommitted change of another
  session to it and to `packages/core`); everything else passed, the harness 58 of 58 (the
  four `queue/anim_*` with them; no other script's output changed), the host's unit tests
  43 passed, sets, allocs, dev, net and real. blitz-release-smoke: fail before any desktop
  part, `zig build install` of boink stops at `src/scope.zig:251:57: error: missing struct
  field: el`, in another session's uncommitted change to `zig/boink/`.
- **Deviations.**
  - One clock for all documents, not one per document: each document still sees a time that
    only moves forward, and windows stay in step (the design's 5.4 "one host clock").
  - A new carried crate, `stylo_atoms` (one line): Servo's media feature table needs a static
    atom; the alternative, a lazily built table in Stylo, is a larger change.
  - The reduced-motion source is the portal's own `reduced-motion` key (the portal defines
    one), with GNOME's `enable-animations` as the fallback the queue named.
  - 0037 sets a new transition whose delay is over to running right after the traversal that
    made it (Stylo would do it at the next resolve), so `transitionrun` and `transitionstart`
    come together, as the spec's "idle → active" row says.
  - The harness's `wait` now also moves the animation clock, and `settle` runs queued
    events; no existing script changed its output.
- **Follow-ups.**
  1. Servo-mode Stylo starts a CSS transition when an animation changes a property that also
     has a `transition` (seen in a blitz test: an element with `transition: opacity` and an
     opacity `@keyframes` got `transitionrun` events). CSS Transitions defines both the
     before-change and the after-change style with animations "updated to the current time",
     so animation progress alone should start nothing. Likely a Stylo bug; check and decide
     under the patch rule (Tailwind's `transition` plus `animate-*` on one element meets it).
  2. Pseudo-elements get no starting style (Stylo 0003 covers the element only).
  3. Reduced motion on macOS and Windows (with Q7).
  4. The overlay scrollbars' fade runs on real time in Blitz (`scrollbar_activity`), so in the
     harness `expect animating` can see it for about a second after a wheel step.
  5. The `until` step does not move the virtual clock.
  6. Steps A4 onward (leaving blocks, `transition:css`, built-ins) are the shared queue's,
     after W6.

### Q8a, Q8b, Q8c and Q4b: animations and transitions, the harness's timing, a translucent accent (2026-11-23)

Desktop work queue items Q8a, Q8b, Q8c and Q4b, each checked against the patch rule first.
Carried patches: Stylo 0004, 0005 and 0006, Blitz 0038 (a note each in their READMEs); the
harness (`uiscript.rs`); tests `queue/anim_mix` and `queue/anim_timing` (new), `queue/anim_starting`
and `queue/accent` (a case and a row more), 5 Blitz tests.

| Item | Spec | Before | Decision |
|---|---|---|---|
| Q8a | [CSS Transitions 1](https://drafts.csswg.org/css-transitions-1/#starting) §3: "define the before-change style as the computed values of all properties on the element as of the previous style change event, except with any styles derived from declarative animations such as CSS Transitions, CSS Animations ([CSS3-ANIMATIONS]), and SMIL Animations ([SMIL-ANIMATION], [SVG11]) updated to the current time. Likewise, define the after-change style as the computed values of all properties on the element based on the information known at the start of that style change event, but using the computed values of the animation-* properties from the before-change style, excluding any styles from CSS Transitions in the computation, and inheriting from the after-change style of the parent. Note that this means the after-change style does not differ from the before-change style due to newly created or canceled CSS Animations." "Note that above rules mean that transitions do not start when the computed value of a property changes as a result of declarative animation (as opposed to scripted animation)." | A new animation of a property with a `transition` fired `transitionrun` (a transition started from the animation's first value, canceled at the next resolve); when an animation without a forwards fill ended, a transition ran from its last value back to the base value (`#m1`: at 0.5, then 300 ms back to 1) | a bug: Stylo 0004. Gecko (Stylo's own other path) does neither: its animation-only restyles start no transitions (`process_animations` returns early `for_animation_only`), and it creates CSS Animations after the traversal |
| Q8a (found by its test) | [CSS Animations 1](https://drafts.csswg.org/css-animations-1/#animations) §3: "An animation does not affect the computed value before the application of the animation (that is, when the animation-name property is set on an element) or after it is removed." | Removing Tailwind's `animate-bounce` left the element at its last offset (`translateY(-5px)`) for good | a bug: Stylo 0005 |
| Q8b | [CSS Transitions 2](https://drafts.csswg.org/css-transitions-2/#defining-before-change-style) §3.3: "If an element does not have a before-change style for a given style change event, the starting style is used instead of the before-change style to compare with the after-change style to start transitions"; §3: "The owning element of a transition refers to the element or pseudo-element to which the transition-property property was applied that generated the animation." | A new `::before` with a `@starting-style` rule showed its final value at once | missing feature: Stylo 0006 (small: the pseudo-element's rules cascaded with its starting-style rules, as a pseudo-element of the element) |
| Q8c | none (the harness) | `until` ran the real loop but never moved the virtual clock, so a transition could not be waited for; Blitz's own scroll animations read `SystemTime` | the host: no patch (Blitz takes no clock for them) |
| Q4b | [CSS UI 4](https://drafts.csswg.org/css-ui-4/#widget-accent) §7.1: "If the color supplied is partially or fully transparent, the user agent must first pre-compose it over the Canvas system color and use the resulting (now opaque) color as the accent color." | A translucent accent was painted as is: the page showed through where the input's background is transparent, the dark scheme's Canvas was ignored, and 0034 picked the tick's colour from the accent without its alpha | a bug against a "must": Blitz 0038 |

- **Root causes.**
  - Q8a: Servo's `process_animations_for_style` called `update_animations_for_new_style` (which
    creates and cancels CSS Animations) before `update_transitions_for_new_style`, so the
    before-change style (`apply_active_animations`) saw a new animation that the after-change
    style (cascaded before it existed) did not. And `apply_active_animations` adds only the
    values of animations that give one now, so a property whose animation ended kept, in the
    before-change style, the value of the previous resolve.
  - 0005: canceling an animation did not mark the set dirty, so the style, cascaded with the
    animation's value, was not cascaded again; the empty set then stopped Blitz's restyles.
  - Q8b: 0003 gave the starting style to elements only.
  - Q8c: `until` called `pump` only. The scrollbar fade of the item does not happen in our
    build: the fade is behind blitz-dom's `scrollbars` feature (`cfg!(feature =
    "scrollbars")` in `show_scrollbars`), enabled through `blitz-paint/scrollbars`, which the
    host does not enable (`cargo tree -e features`). Measured: after `wheel` on `m3/scroll`'s
    list, `expect animating false` holds at once. The real-time Blitz animations the harness
    can meet are the smooth scroll (a fragment link under `scroll-behavior: smooth`, 300 ms)
    and the touch fling (no touch in the harness).
  - Q4b: `draw_input` used the accent's colour with its alpha.
- **Stylo 0004** (+104 −7): the transitions are updated first, with the animations as they
  were (the after-change style was cascaded with them); for the properties of the element's
  CSS Animations that give no value now (`properties_without_animated_value_at`, new), the
  before-change style takes their values from the old style cascaded without animation rules
  (one more cascade, only in the style change where an animation stops giving a value).
  Limits: pseudo-elements get the ordering part only; the old style is cascaded with the
  current parent (an inherited animated property whose animation ended in the same style
  change as its parent's change takes the new inherited value). **0005** (+6): the set is
  marked dirty when an animation becomes canceled. **0006** (+41 −9):
  `maybe_resolve_starting_style` takes the pseudo-element and the element's primary style.
- **Q8c, host** (`uiscript.rs` +68 −3).
  - `until MS expect ...`: after each loop turn the animation clock moves by the turn's wall
    time (at most MS in all), the documents resolve and the queued transition and animation
    events run (`advance` without its settle; the step settles once at its end).
  - `finish_blitz_animations`: after a step that started one of Blitz's own animations (no
    document animated before the step, one does after it, and no CSS transition or
    animation is pending or running: `get_animations` of the root), the harness resolves in
    real time until it ends, at most 2 s (`BLITZ_ANIM_MS`; over it, the script fails). The
    next step then sees where it ended, on any machine. One beside a running CSS animation
    is not waited for (a documented limit). No Blitz behaviour changed.
- **Blitz 0038** (+95 −4, code +38 −3): the specified accent is composited over the
  element's Canvas (`over_canvas`), before the tick's colour is chosen. Canvas is Stylo's
  value (`Device::system_color`: white light, `rgb(30, 30, 30)` dark) for the scheme
  `is_dark_color_scheme` picks; both are private to Stylo, so `canvas_color` computes the same
  from `color-scheme` and the viewport's scheme. `auto` keeps Blitz's choice (`color`).
- **Tests.**
  - `queue/anim_mix` (new, Q8a): `#m1` (plain CSS: `transition: opacity 300ms` and a 1 s
    fade, no fill) and `#m2` (Tailwind `transition` and `animate-bounce`) get their animations
    from a class; no `transitionrun`, `#m1` follows the fade (0, 0.15, 0.5) and is at 1 just
    after it, with no transition; removing the bounce gives `transform: none`, and nothing
    animates. `anim.roc` and its Tailwind CSS (`anim_tw.css`, regenerated with 4.3.5) gain
    the elements.
  - `queue/anim_starting` (Q8b): `#s3::before` fades in from its `@starting-style`: a
    transition on `#s3` at each show, its `transitionrun` reaching `#s3`'s handler.
  - `queue/anim_timing` (new, Q8c): `until 3000 expect css #t1 opacity "1"` and the
    `transitionend` it brings; a click on a fragment link under `scroll-behavior: smooth`,
    then `expect animating false` and the scroll at its end (948); a wheel step: nothing
    animates. Three runs gave the same output.
  - `queue/accent` (Q4b): row `half`, red at 50% on a blue row with transparent input
    backgrounds: the pink of red over white, a black tick and gap (golden blessed at 180x348;
    the rows above unchanged).
  - Blitz tests `accent_color`: 5 more (4 fail without 0038).
- **Remove-the-patch checks** (2026-11-23; each patch reversed in the patched source, the
  host rebuilt, then applied again):
  - Stylo 0004: `anim_mix` fails on 5 lines (two `transitionrun` at the start; `#m1` at 0.5
    with a running `transition opacity` after its fade; a third `transitionrun`; `animating:
    true`).
  - Stylo 0005: `anim_mix` fails on `#m2`'s transform (`matrix(1, 0, 0, 1, 0, -4.998977)`).
  - Stylo 0006: `anim_starting` fails on its two new lines (no animation on `#s3`, no `s3
    run`).
  - Blitz 0038: 928 of the accent golden's 62,640 pixels differ (it allows 62).
  - Harness, `until` not moving the clock (a mutant): `anim_timing` fails (`#t1` stays 0.2,
    no `t1 end`). Harness, `finish_blitz_animations` not called (a mutant): it fails
    (`animating: true`, the scroll at 0, then 0 again after the wheel).
- **Upstream checks.** Blitz (dev checkout, the Stylo series to 0006 and `stylo_atoms`
  patched in): blitz-tests 475 passed, the same 2 failed (`inline_svg_restyle`); blitz-dom
  (`--no-default-features --features svg,woff,accessibility`) 131 passed, the same 1 failed;
  blitz-paint 12 passed; `cargo check` of blitz-dom (`writing-mode,resolve-stats`),
  blitz-paint, blitz-shell, dioxus-native-dom, blitz-vibey-script: no code warnings. Stylo:
  `cargo test --lib` 8 passed, no new warnings.
- **CI** (`CI_TIMEOUT=1500`, one step at a time): blitz-window 37 s (the theme check and
  the animation window check with the new `anim.roc`), blitz-windows 6 s,
  blitz-dev-window 28 s, blitz-a11y 22 s, blitz-cross 264 s (4 targets),
  blitz-release-smoke 287 s: pass. blitz-test in this checkout: the first run 572 s
  failed on one line of the real IO suite, `fsprobe: standard output differs` (`run canceled
  timed out, child alive` for `child gone`: a child-process timing race in `--boink-run`,
  outside the harness); the suite alone then passed twice (22 of 22). A second run (344 s)
  failed on `scripted: ctxtask output differs` ("unexpected view"), from another session's
  uncommitted edits of `packages/core` and `tests/dvui/scripted/ctxtask.roc`. In a clean
  worktree (HEAD plus this work's files only) blitz-test passed, 815 s: the harness 60 of
  60 (with `queue/anim_mix` and `queue/anim_timing`), the host's unit tests, sets, allocs,
  dev, net and real.
- **Deviations.**
  - Q8a found a second Stylo bug (0005) in its own test, fixed in the same item.
  - Q8c: the item's scrollbar fade does not occur in our build (the feature is off), so the
    harness's fix covers Blitz's real-time animation that does occur, the smooth scroll; the
    window path is unchanged.
  - Q4b: Blitz 0038 copies Stylo's two Canvas values and its scheme rule (both private to
    Stylo) rather than patching Stylo to expose them.
- **Follow-ups.**
  1. Stylo 0004's stale-value part for pseudo-elements (`process_animations_for_pseudo` has
     no cascade of the old style without animations).
  2. If the host enables `blitz-paint/scrollbars` some day, its fade reads `Instant`: the
     harness's `finish_blitz_animations` then waits for it too (up to 700 ms per wheel step).
  3. A Blitz real-time animation beside a running CSS animation is not waited for by the
     harness.

### Q9: edit reports on the desktop (WRITES W5; 2026-11-24)

Desktop work queue item Q9, the desktop side of W5 (31af842).

- **Wiring.** `say!` kind 10 (`Ctx.edit!(op, nums)`) calls the new hosted `Host.edit! : Str,
  Str => {}` (`platforms/blitz/main.roc`, `Host.roc`; `ops.roc`, `keep.roc` and
  `ops_keep.roc` are made from main.roc by `scripts/blitz.sh`, so all four flavors have
  it; glue regenerated). The Rust host's `roc_edit` (`hosted.rs`) calls
  `engine::add_edit`, which calls the new engine entry `boink_engine_add_edit`
  (`engine/engine.zig`, `E.addEdit`) at once, during the act; it does so only while the
  engine runs (`boink_engine_running`), so a task's `Ctx` on its fiber reaches nothing (the
  engine would ignore it). The numbers are parsed by the engine. No queueing: `runActs`
  sets the reported lists before the acts and clears them after the refresh.
- **Stored mark.** The desktop's host code reads the engine's op buffer, not template
  ops, so the mark needed nothing there (the shared `compile.zig` reads it). The one
  desktop match on an each's view, `tests/blitz/scripted/ctxtask.roc`, now matches
  `Keyed(_, Each(...))`, as the DVUI copy does.
- **Test** (`scripts/blitz.sh edits`, run by `sets`, so in blitz-test):
  `tests/blitz/sets/edits.roc` (the web's `examples/edits_l3/app.roc` on the plain desktop
  platform, 100 rows, each with an inner list) with `edits.txt` under `--boink-check`. Its
  `expect delta` lines bound the hole and keys calls of each applied report (0 to 4 for
  swap, remove, move, noop, clear; one range keys call for append, prepend, insert), and
  its `allocs` lines the Roc allocations of swap, remove and append. A report that does not
  fit (`past`: insert at 99999; `twostep`: an applied append, then a removal past the end)
  must reconcile in full (300 to 1,000 calls) with the right rows, and a swap after them
  applies again. Then a copy whose handlers name `rows` without `=` runs the script
  without its `expect delta` lines: the same DOM after every step, and per click the
  calls without -> with reports: swap 403 -> 2, remove 395 -> 2, append 403 -> 11, prepend
  407 -> 7, insert 415 -> 11, move 415 -> 2, update 415 -> 10, noop 415 -> 2, past 419 ->
  419, twostep 423 -> 424 (the applied append's range keys call, then the full
  reconcile), swap again 423 -> 2. Roc allocations without -> with: swap 402 calls /
  15,272 bytes -> 1 / 56, remove 404 / 29,548 -> 11 / 14,636 (the rest is the app's
  `remove_at`), append 407 / 21,216 -> 16 / 6,344.
- **Without the wiring.** A mutant platform (`edits_mutant.roc`, generated and gitignored)
  whose `say!` drops kind 10 must fail the script; it does, with 52 failures. A handler
  that names `=rows` promises its reports, so without them the engine leaves the rows as
  they were: the debug check reports a broken read set, and the texts, counts and render
  law fail, at the applied steps and at `past` and `twostep` (the fallback runs only when
  a report arrives). A host that queued the report until after the act behaves the same.
- **Measurements** (biglist has no list edits, so the test app at more rows, harness,
  no check): swap 1,000 rows 4,003 -> 2 calls and 4,002 allocations / 152,072 bytes -> 1 /
  56; remove 3,995 -> 2 calls, 4,010 / 390,784 -> 17 / 239,072. At 10,000 rows: swap 40,003
  -> 2 calls, 40,002 / 1,520,072 -> 1 / 56; remove 39,995 -> 2 calls, 40,014 / 3,176,472 ->
  21 / 1,656,760. Wall time of 50 swaps and 20 removes at 10,000 rows in the harness: 8.1 s
  -> 7.5 s; the harness's render law (`View.render` of every row after each step) and
  Blitz's resolve dominate it.
- **Allocation limits.** New: `reports/sets/edits.swap 1 56`, `.remove 11 14636`,
  `.append 16 6344` (the steps with reports). No existing limit changed: no desktop
  example uses `on_edit`, and the stored mark allocates nothing in their updates
  (blitz-test's allocs step passed on the old limits).
- **CI** (one step at a time, capped, `CI_TIMEOUT=1500`, in this checkout): blitz-test
  pass (with `edits` and `scripted: ctxtask ok`), blitz-windows, blitz-dev-window,
  blitz-a11y, blitz-cross (4 targets) and blitz-release-smoke pass. blitz-window
  failed once on the Q8 animation window check (186 frames, the last 2,881 ms after the
  first, want within 2,000 ms; load average about 9) and passed on two reruns (the last
  frame at 1,004 and 1,000 ms): a timing flake under load, unrelated to edits.
- **Follow-ups.** Q9a (the engine's report lists at deinit: `edits.txt` has `exit-heap
  1024` until then; an engine change), Q9b (examples that report their edits).

### Q11 and the Ui labels (WRITES W6; 2026-11-24)

Desktop work queue item Q11 (the W6 gate measurement, asked by the boink session) and the
`packages/ui` part of Q12. Measured in a clean worktree of 2faaf36 (W6 step 1) with these
edits, as the checkout had the boink session's unfinished edits; on 49b2345 every hole call
and allocation below was the same.

- **The option.** `BOINK_ENGINE_GATES=0` in `host/build.rs` (beside `BOINK_ENGINE_SETS`) writes
  `gates = false` into `engine_options`, which the adapter's `Native.gates` reads. Without
  gates `compile.zig` compiles a gate op as its child (an `each_eq` is an `each`, a
  `focus_eq` a `focus`, the `each_with` fingerprint goes) and the adapter keeps no model
  before a write. The default stays on.
- **Sizes** (`size`, x86_64 Linux, release host): the engine object (`boink_engine_zcu.o` in
  `libboink_engine.a`) text 114,564 bytes with gates, 109,601 without (-4,963, -4.3 %); a
  linked app's text: counter 29,033,750 -> 29,028,742 (-5,008), `examples/blitz/todos_l3/todos.roc`
  29,193,498 -> 29,188,618 (-4,880), 0.017 %; data and bss unchanged. (On 49b2345: 146,987
  -> 141,976, apps -4,936.)
- **Gates off** (`BOINK_ENGINE_GATES=0 scripts/blitz.sh test`): all passed, with the sets,
  scopes, edits and allocs steps (allocation limits unchanged) and the `each_with` apps
  (`m5/ui-*`, the ticker). A gated form as a child: the `each_eq` copies of todos and
  switch_keys pass with the hole calls of `each`. The `each_eq` copy of `sets/edits` keeps
  the right DOM but gets no edit report applied (a full reconcile per click, 395 to 423
  calls; 9 `expect delta` failures), where `each` applies them: a transparent gate loses
  the stored list of the `each` after it (`hostlib/engine`, for the boink session; it matters
  only if gates are compiled out while an app keeps `each_eq`).
- **E3** (the gates host with sets; `.tmp` copies with `each` -> `each_eq`; no app has a
  `focus`). Hole and keys calls of the step, then Roc allocations (calls / bytes):

  | Script, step | `each` | `each_eq` |
  |---|---|---|
  | m3/todos add (no labels) | 23; 6 / 456 | 11; 6 / 467 |
  | m3/todos toggle | 11; 6 / 568 | 11; 7 / 752 |
  | m3/todos remove | 5; 6 / 416 | 5; 6 / 600 |
  | m3/todos, whole script | 367 | 168 |
  | m3/todos add, labels and a report | 11; 6 / 416 | 11; 7 / 483 |
  | m3/todos toggle, labels | 11; 6 / 568 | 11; 7 / 752 |
  | m3/todos remove, labels | 5; 6 / 416 | 5; 6 / 600 |
  | m3/todos, labels, whole script | 168 | 168 |
  | perf/keys bump (per click; no labels) | 4; 8 / 1,232 | 3; 8 / 1,232 |
  | perf/keys bump, labels | 3; 8 / 1,232 | 3; 8 / 1,232 |
  | perf/keys rows | 2,004; 14,003 / 1,824,072 | 2,004; 14,005 / 1,842,088 |
  | perf/keys shift | 2,004; 2,008 / 80,920 | 2,004; 2,011 / 130,944 |
  | sets/edits swap (labels and reports) | 2; 1 / 56 | 3; 5 / 9,004 |
  | sets/edits remove | 2; 11 / 14,636 | 3; 14 / 17,902 |
  | sets/edits append | 11; 16 / 6,344 | 11; 17 / 9,588 |
  | sets/edits past, twostep, reset (no report fits, a plain write) | 419, 424, 15 | 7, 7, 7 |

  "Labels" is a copy with `Html.scope("todos", ...)` (`"rows"`) around the list and
  `.writes(...)` on the root handlers; todos' add reports its append (`Html.on_edit`).
  Without labels `each_eq` saves what a label would (typing in the new-todo field calls
  85 -> 20 holes); with labels and reports it saves nothing in any step of todos and
  switch_keys, and costs a call on a reported swap, remove or move of sets/edits (2 -> 3),
  and allocations everywhere (the gate's list compare: swap 1 / 56 -> 5 / 9,004 bytes,
  shift +50,024 bytes). It saves only on writes that are "all" for the list: a report that
  does not fit and a plain write of the list (419 -> 7; those steps of `edits.txt` then
  fail their own bound of 300 to 1,000 calls, which checks the fallback).
- **The rule** (proposed by the boink session): no saving with labels and reports, and an
  allocation cost, so the desktop default stays `each` (as it is: `Html.each` has no gate).
  The gates cost about 5 KB of a 29 MB app, so they stay compiled in and opt-in (`each_eq`
  where a list's writes are "all", e.g. root replies), not compiled out; compiling them out
  would also drop the reports of an `each_eq` (above). `gates = true` stays the build
  default; `BOINK_ENGINE_GATES=0` is there for the decision of W6.
- **The ticker** (`tests/blitz/sched/apps/ticker.roc`, `BOINK_SCRIPT_CALLS=1`, a new
  switch of the script driver: the engine's calls per step and in all). Its `each_with`
  in `Html.scope("exchanges|shared", ...)` calls 310 holes over the script against 233
  today (seed 0, the golden unchanged): each task write from a row (7 per write today)
  calls 10, every row, because the pair scope turns the fingerprint off (W4b) and a write
  through the row's `Part` writes both sides of the pair; the fingerprint found the shared
  state unchanged and refreshed the writer's row only. Narrowing from Roc did not bring it
  back: the button's handler `.writes("@local")` 302, the task in `Html.scope("@local",
  ...)` 302 (a task node's writes are all in the engine and the adapter, `ACT_DEPS`, so the
  scope does not reach them; a test giving them the subscription's label set changed
  nothing, as a write of `@local` still wakes every row that reads the list), the button
  in `Html.focus(Lens.local({}), ...)` 310. The gate (no more hole calls) fails, so the
  wrap is **not** applied; it is W6's case 3 (WRITES 5, a plain write of a `Shared` part)
  reaching task writes too, for the boink session. Without a scope, once W6 drops the
  fingerprint, every write refreshes every row (case 2).
- **Ui labels** (Q12, the boink session's rule): `Ui.select` and `Ui.tree` take a first
  `labels : Str`, the pair of the list's paths and the state's, and put their `each_with`
  in `Html.scope(labels, ...)`, so the each sits directly under a pair scope
  (`Slot.labelled` holds; no fingerprint):

  ```roc
  select : Str, Str, Lens(s, Ui.Select), (s -> List(Ui.Option)) -> View(s)   # labels, id, lens, options
  tree : Str, Str, Str, Lens(s, Ui.Tree), (s -> List(Ui.TreeItem)) -> View(s) # labels, id, label, lens, items
  table : Str, Str, Lens(s, Ui.Table), Lens(s, List(a)), (a -> Str), List(Ui.Column(a)) -> View(s) # labels, id, ...
  ```

  A tree's rows follow its expanded nodes, so the left side names the state too
  (`"files tree|tree"`; `"tree|tree"` for constant items); a select with constant options
  `"fruit|fruit"`. With the two alone, `m5/ui-table` rose 2,122 -> 2,174: the table's
  scroll handler (`Html.on_window_scroll`, then a write through a lens with no name, like the
  `on_at` family W6 removed: W6 case 1)
  writes all, which now refreshes the tree's rows that the fingerprint skipped. So
  `Ui.table` also takes `labels` (the caller's path of its state, `"table"`), the write
  labels of that handler. Hole calls of the widgets app (`examples/widgets_l3/blitz.roc`)
  before -> after, every script's output unchanged: ui-select 2,743 -> 2,700, ui-menu 1,725
  -> 1,710, ui-dialog 2,707 -> 2,683, ui-slider 9,632 -> 9,546, ui-tree 1,753 -> 1,738,
  ui-table 2,122 -> 2,099, ui-look 3,350 -> 3,321. Callers: the `Ui.roc` select expect
  (`"s|s"`); `examples/widgets_l3/Widgets.roc` (shared with the web app and
  `tests/e2e/widgets_test.roc`): `Ui.select("fruit|fruit", "fruit", ...)`,
  `Ui.tree("tree|tree", "files", "Files", ...)` and `Ui.table("table", "people", ...)`
  (changed). No other caller in the repository.
- **Edit lists at teardown** (2faaf36, Q9a): `tests/blitz/sets/edits.txt` drops its
  `exit-heap 1024`; the harness's 0 holds. The reported remove still makes 11 allocations,
  14,636 bytes (the limit `reports/sets/edits.remove 11 14636` stands; swap and append
  unchanged too).
- **CI** (one step at a time, capped, `CI_TIMEOUT=1500`, in the worktree of 2faaf36 with
  these edits): test (`zig build test`), blitz-test, blitz-window, blitz-windows,
  blitz-dev-window, blitz-a11y, blitz-cross (4 targets), blitz-release-smoke pass;
  e2e-web 52/52 on a rerun (the first run lost its server at port 8788 after sockets_l3_test,
  every later test "connection refused"; another session shares the port). On 49b2345 the same steps and e2e-web (52/52) passed.

### Q10, Q13, Q9b and Q8d: a canceled child, the animation window check, todos' reports, pseudo-element animations (2026-11-24)

Desktop work queue items Q10, Q13, Q9b and Q8d, in that order. Measured in a clean worktree
of af0ed97 with these edits (the checkout has the boink session's uncommitted W6 edits).
Q8d was checked against the patch rule first: a bug against CSS Transitions 1 §3 (below).
One carried patch: Stylo 0007 (a note in its README).

| Item | Spec | Before | Decision |
|---|---|---|---|
| Q10 | none (the host) | A canceled `Process.run!` returned as soon as its child had been sent SIGTERM; the child was reaped later, on the pool thread. Code right after the cancel (fsprobe's `kill -0` check) could see the child alive or a zombie. The same for a spawned child at its scope's end (fsprobe slept 100 ms before looking) | a race in our host: fixed in the host and the scheduler, no patch |
| Q13 | none (the check) | `anim_window_check` wanted the last frame within 2,000 ms of the first, wall time from the start | the check: it follows the host's report of the animations' end |
| Q9b | none (an example) | `examples/blitz/todos_l3/todos.roc` reported nothing: every add reconciled the list with a keys call | the example: the add is an `Html.Edit` `Append` |
| Q8d | [CSS Transitions 1](https://drafts.csswg.org/css-transitions-1/#starting) §3: the before-change style has "any styles derived from declarative animations such as CSS Transitions, CSS Animations ... updated to the current time"; the after-change style is computed "excluding any styles from CSS Transitions in the computation"; "Note that above rules mean that transitions do not start when the computed value of a property changes as a result of declarative animation (as opposed to scripted animation)." [CSS Transitions 2](https://drafts.csswg.org/css-transitions-2/#transitions) §3: "The owning element of a transition refers to the element or pseudo-element to which the transition-property property was applied that generated the animation." | A `::before` with `transition: opacity` and an opacity animation started a transition during the animation and another when it ended (no forwards fill) | a bug: Stylo 0007 |

- **Root causes.**
  - Q10: `io_wait` ends a canceled wait at once and only then cancels the operation; for
    `run` the cancel hook sends SIGTERM to the child's group and the pool thread reaps it
    whenever its poll wakes. So `Task.timeout!` returned, and fsprobe's next call ran,
    while the child could still run or be a zombie (`kill -0` succeeds on a zombie). Under
    load the window grows. Shown with a faster probe (a copy of fsprobe whose check reads
    `/proc/PID/stat`, a file job instead of a `sh` child): on the old host 30 of 30 runs
    print "child alive" for both the canceled run and the spawn scope; on the new host 30
    of 30 print "child gone" (load average 7 to 10, a capped cargo build beside). A second,
    smaller race was in the test: the 300 ms timeout (and the spawn scope's 200 ms) could
    end before `sh` wrote its pid under load ("no pid").
  - Q13: the check measured the last frame from the first in wall time. The cause of the
    2,881 ms run is not known: eight runs under a capped cargo build (load 5 to 6) ended
    the animation at 989 to 994 ms with one frame after it. The check now reports both
    numbers, so a late end (the clock or the start delayed) and frames after the end (a
    window that does not idle) can be told apart.
  - Q8d: a pseudo-element's matched rules do not include its CSS Animations (Servo's
    `process_animations_for_pseudo` adds them after the update), so its after-change style
    had none while the before-change style had them at the current time: each restyle of
    the animating `::before` compared 0.15 (say) with 1 and started a transition. And 0004
    dropped stale animated values from the before-change style for elements only.
- **Q10, fix** (`sched.rs` +69 −1 with a unit test, `tasks.rs` +75 −7, `procs.rs` +15 −1,
  `procs_portable.rs` +13):
  - The scheduler gets a shielded wait (`begin_shielded_wait`, `end_shielded_wait`): a
    wait that a cancel does not cut short, which a canceled task can make (the scope
    close's wait for its children already was one). The time it takes is the host's: the
    watchdog's clock of a canceled task starts again after it.
  - Kind 50 (`run`) waits in `io_wait_join`: when the wait is canceled the operation is
    canceled and the task waits, shielded, for the operation's own completion, which the
    pool thread posts after the child was reaped (at most the 2 s SIGKILL grace).
  - A spawned child released at its scope's end on the task's own fiber
    (`release_proc_joined`, `procs::release_join`): the scope waits, shielded, for the
    pump's exit notice (posted after the reap). A task torn down on the main stack (abandon)
    only releases, as before. Windows' module gets the same `release_join`.
  - fsprobe (`tests/blitz/real/apps/fsprobe.roc`; the golden is the DVUI one, unchanged):
    the canceled run is a `Task.race!` of the run and a wait for its pid (looking every 5 ms,
    at most 1,000 times), the spawn scope ends once its child wrote its pid, and the 100 ms
    sleep before the scope-end check is gone.
  - Evidence: the real IO suite (`tests/blitz/real/run.sh`, 22 checks) 30 times in a row,
    each run capped at 300 s, beside a capped cargo build of the host (three cycles of
    `cargo clean -p` and build): 30 of 30 passed, load average 2.8 to 8.2. fsprobe alone 30
    times beside a cargo build (load 7 to 8): 30 of 30. The exit check's counts are as
    before (fsprobe: 1 stale completion, the canceled run's, 0 misused).
- **Q13, fix** (`window.rs` +28 −3, `scripts/blitz.sh`): the window loop notes the frame
  at which no window's document animates any more (after one did) and the idle report adds
  `the animations ended N ms after the first, M frames after their end` (or `animating
  still`). The check wants at least 10 frames, an end, and at most 3 frames after it
  (`ANIM_AFTER`; the `animationend` handler's model write redraws once): no wall-time bound.
  With the A0 fix removed (`resolve(0.0)`, a mutant): 457 frames, `animating still`, the
  check fails ("the animations never ended"). Passing runs: 136 to 149 frames, the end at
  989 to 994 ms, 1 frame after it.
- **Q9b** (`examples/blitz/todos_l3/todos.roc`): the form's submit is `Html.on_edit(todos_lens,
  "submit", ...)` with `.writes("=todos draft next_id")`; `add` gives `Append(model,
  [todo])` or `Keep(model)` for a blank draft. The list and the count are in
  `Html.scope("todos", ...)`, the field in `"draft"`, the Theme button in `"dark"`. A remove
  is the item's own (`on_click_remove`, drop self since W4a), which needs no report; the
  toggle is an item write. The example has no clear-completed (TodoMVC's
  `examples/blitz/todomvc` is a template whose list is a computed `keep_if`, so its
  removes do not fit an edit of a stored list). Hole and keys calls per step
  (`BOINK_UI_TRACE`; before, labels alone with the `=` dropped, labels and the report):

  | Script, step | Before | Labels | Labels and report |
  |---|---|---|---|
  | m3/todos type "milk" / "eggs" / "bread" / "  " / "tea" | 20 / 44 / 85 / 46 / 33 | 12 / 12 / 15 / 6 / 9 | 12 / 12 / 15 / 6 / 9 |
  | m3/todos the first add (an empty list) | 11 | 11 | 11 |
  | m3/todos submit "eggs" | 17 | 17 | 11 |
  | m3/todos Enter "bread" | 23 | 23 | 11 |
  | m3/todos Enter on a blank draft (`Keep`) | 23 | 23 | 4 |
  | m3/todos Enter "tea" | 17 | 17 | 11 |
  | m3/todos toggle (each of 3) | 11 | 10 | 10 |
  | m3/todos remove (each of 2) | 5 | 4 | 4 |
  | m3/todos, whole script | 367 | 188 | 145 |
  | m3/todos-look Enter "eggs" | 17 | 17 | 11 |
  | m3/todos-look Theme | 17 | 2 | 2 |
  | m3/todos-look, whole script | 125 | 69 | 63 |

  The report saves the keys call and the holes of the other items on each add (17 to 23 ->
  11, the same at any list length), and everything on a blank add. Every script's output
  and the goldens are unchanged (`--boink-check` after every step).
- **Allocation limits.** `m3/todos.add` 6 / 456 -> 6 / 416 (the reported append builds no
  keys list; the reason is in `tests/blitz/alloc_limits.txt`). Toggle and remove
  unchanged (6 / 568, 6 / 416). The labels without the report would cost 7 / 472 on the
  add. The allocation gate's mutant still fails on its limits.
- **Q8d, Stylo 0007** (+93 −11, `matching.rs`): `process_animations_for_pseudo` cascades the
  pseudo-element's after-change style with its animations at the current time
  (`pseudo_style_with_animations`, new) before the transitions are updated, and
  `without_stale_animation_values` cascades the old style as a pseudo-element of the
  element (the element's primary style passed in), so 0004's stale-value half covers
  pseudo-elements. The 0004 README note that the ordering half covered pseudo-elements was
  wrong (the missing animations in the after-change style started transitions anyway);
  corrected.
- **Tests.** `queue/anim_mix`: `#m3::before` (`transition: opacity 300ms`, height 0 so the
  layout of the other scripts stays) gets the 1 s fade from `#mix` with `#m1`; `expect
  animations #m3 1` during it, 0 after it, and no "mix run" in the log. Without 0007 it fails
  on 4 lines (a running `transition opacity` beside the fade, a "mix run" during the fade
  and one after it). Each half reversed in the patched source (the host rebuilt): without
  the after-change half the same 4 lines; without the stale-value half 4 other lines (a
  "mix run" and a running transition after the fade, `expect animating false`).
  Sched unit test `a_shielded_wait_outlasts_a_cancel`.
- **Upstream checks.** Stylo `cargo test --lib` with `stylo_atoms` patched in: 8 passed, no
  new warnings. Blitz (the worktree's patched source, the Stylo series to 0007 and
  `stylo_atoms` patched in): blitz-tests 475 passed, the same 2 failed
  (`inline_svg_restyle`).
- **CI** (one step at a time, capped, `CI_TIMEOUT=1500`, in the worktree of af0ed97 with
  these edits): blitz-test 443 s (the harness 60 of 60, the host's unit tests 43 and the
  scheduler's 15, sets, scopes, edits, allocs with its mutant failing on `m3/todos.add`,
  dev, net, real 22 of 22), blitz-window 35 s (the animation window check: 129 frames,
  the end at 992 ms, 1 frame after it), blitz-windows 6 s, blitz-dev-window 27 s,
  blitz-a11y 20 s, blitz-cross 538 s (4 targets, Windows' `procs_portable` with it),
  blitz-release-smoke 266 s: pass. `roc check` of todos.roc and fsprobe.roc against
  this checkout's packages (with the boink session's edits): no errors.
- **Deviations.**
  - Q10 changes the scheduler (a shielded wait any host code can use) and makes a canceled
    `run` and a scope end wait for the child, up to the 2 s SIGKILL grace for a child that
    ignores SIGTERM; before, they returned at once and the child lived on unseen.
  - Q10 also changes the desktop copy of fsprobe (the DVUI app is unchanged; the DVUI host
    has the same race, `jobs.zig`, not this session's).
  - Q13: the cause of the original late run is not found; the check no longer depends on it.
  - Q9b: labels as well as the report (the report needs the `=todos` label, and the other
    handlers' labels are what saves on typing); no clear-completed exists in this example,
    and destroy keeps drop self.
  - Q8d found a second half (the after-change style) besides the one queued.
- **Follow-ups.**
  1. The DVUI host's canceled `run!` and scope end have the same race (`platforms/dvui/host/
     jobs.zig`, `tasks.zig`; tests/dvui/apps/fsprobe.roc sleeps 100 ms before its check).
  2. If the animation window check fails again, its report says whether the animations
     ended late or frames went on after the end.
  3. TodoMVC (`todomvc`): its clear-completed and destroy could report removes only if
     its list were stored and boink emitted the reports (W5 for templates).

### Q5: large documents (2026-11-24)

Desktop work queue item Q5: what still grows with the document after D1, measured, ranked,
and decided under the patch rule (perf defects only: work that grows with the document for a
local change, or a cost a straightforward fix removes without a change of behaviour).

- **Measurement.** Two tools. (1) `perf::tests::frame_bench` (`platforms/blitz/host/src/perf.rs`,
  ignored; `tests/blitz/perf/q5.sh` runs it): documents built with the op applier (rows of a
  flex list, a long document of paragraphs, a 3-cell table, an ordered list), 1,000 and 10,000
  rows, a text field and `:hover` styles; per frame of each case (idle, one row's text, a swap,
  an append, a hover, a wheel step, a key typed in the field) the event, op apply, resolve (with
  Blitz's counters and phase times, patch 0039), paint into a recording scene, the AccessKit
  tree, and whether the window would send it. (2) `BOINK_UI_TIMES=1` on the harness (a `[time]`
  line per step: Roc and the engine, op apply, resolve, paint, tree; the render law is off in
  that mode) with `tests/blitz/perf/q5-edits.txt` (`tests/blitz/sets/edits.roc`, 10,000
  rows, about 90,000 nodes, the page scrolls) and `q5-biglist.txt` (`examples/biglist_l3` `plain`,
  10,000 rows mounted in a scrolling box). No `perf record` (perf_event_paranoid 4) and no
  flamegraph: phase timers instead. Release build, machine shared (load 3–6).

  Frame bench, 10,000 rows, median ms (resolve's construction / layout in µs):

  | Case | Text | Swap | Append | Hover | Scroll | Type | Idle |
  |---|---|---|---|---|---|---|---|
  | List (50k nodes): event / resolve / paint / tree | 0 / 2.6 (380/1,380) / 0.6 / 25 | 0 / 2.6 / 0.6 / 24 | 0 / 2.6 / 0.6 / 25 | 0.7 / 0.4 / 0.6 / 26 | 0.7 / 0.4 / 0.6 / 27 | 0.06 / 0.3 / 0.7 / 27 | 0 / 0.02 / 0.6 / 25 |
  | Document (60k): same | 3.9 (540/2,240) / 0.7 / 44 | 4.0 / 0.7 / 44 | 4.0 / 0.7 / 45 | 0.9 / 0.5 / 0.8 / 46 | 0.9 / 0.5 / 0.8 / 45 | 0.4 / 1.0 / 47 | 0.02 / 1.0 / 46 |
  | Table (70k): same | 30.7 (7,070/18,850) / 2.3 / 38 | 30.3 / 2.3 / 38 | 30.0 / 2.2 / 37 | 2.6 / 1.4 / 2.4 / 37 | 2.5 / 1.4 / 2.5 / 37 | 0.9 / 2.6 / 37 | 0.01 / 2.3 / 37 |
  | Ordered list (50k), after 0040 | 5.2 (2,790/1,730) / 0.6 / 27 | 5.4 / 0.7 / 27 | 5.4 / 0.7 / 27 | 0.8 / 0.3 / 0.7 / 28 | 0.8 / 0.3 / 0.7 / 27 | 0.4 / 0.7 / 27 | 0.02 / 0.8 / 26 |

  At 1,000 rows every case is under 0.6 ms of resolve and paint (table 2.5 ms resolve on a cell
  change), the tree 1.4–4 ms. Counters: a text change styles 0 elements, constructs one pass
  over the siblings (10,011), lays out 6, rounds 7; a hover or wheel step styles 6–8 elements
  and lays out none. Mount at 10,000 rows: list 196–242 ms, document 226–250, table 355–361,
  ordered list 163; the first tree 27–54 ms; memory about +120 MB for the 50,000-node list
  (+98–114 MB the table). Apps (`[time]` lines, 10,000 rows): Roc and the engine 0.04–0.4 ms
  per edits step (2 to 11 hole calls) and 0.8–1.0 ms per biglist click or key (its status
  counts the done rows over all 10,000 in Roc: app code); op apply 5–60 µs; the harness's
  selector lookup about 22 ms per step (test only). Edits: resolve after update, swap or append
  **30–32 ms, of it construction 27 ms** (before 0040), the tree 61–81 ms (80,000 nodes);
  biglist: resolve 5–9 ms on a checkbox click, 0.3–0.6 ms on a key, the tree 41–60 ms
  (60,000 nodes).

- **Ranked costs and root causes.**
  1. **The AccessKit tree**, 25–80 ms at 10,000 rows, after **every** frame while an
     assistive technology listens: `window.rs` cleared Blitz's `has_changes` and called
     `build_accessibility_tree` (a walk of the whole DOM, about 0.5–0.8 µs per node) on each
     redraw, hover and animation frames included. Blitz's own shell builds only when
     `has_changes`, but that flag missed bounds changes (our 0011 puts viewport-relative bounds
     in the tree). A defect (a rebuild of the whole tree after a local change, and per frame).
  2. **A list's markers**: construction damage reaches every ancestor, so a `ul`/`ol` is
     constructed again after any change inside it, and `collect_list_item_children` shaped every
     item's marker again (Parley): 27 ms of the edits app's 30 ms. A defect with a
     straightforward, behaviour-preserving fix.
  3. **A table cell's change**, 30 ms at 10,000 rows: construction 7–9 ms (the table's
     `TableContext` rebuilt, because the cell's `CONSTRUCT_BOX` reaches the table) and layout
     19–23 ms (Taffy's grid over all 30,000 cells, their layouts cached). The layout is Blitz's
     algorithm (tables as CSS grid; an auto-layout table in a browser also revisits every
     cell's cached widths): stands. The construction half is the general
     `CONSTRUCT_BOX`-to-every-ancestor design (item 5).
  4. **Hit testing and hover refresh**: 0.7 ms (list) to 2.6 ms (table) per pointer move at
     10,000 rows, plus `refresh_hover` in the next resolve: `hit_inner` tests every child of each
     container on the path with style lookups before its bounds check. O(siblings), as browsers
     walk children; a constant-factor gain only: not a defect, not patched.
  5. **Per-sibling passes** after any change: Taffy's block/flex algorithm over 10,000 cached
     children (1.4–2.2 ms), construction's re-collection of the container's children (0.4 ms;
     2 ms for the edits list), the style traversal's, damage passes' and damage clearing's child
     scans (0.1–0.5 ms). Algorithm design (layout) or Blitz's damage design (construction
     damage to every ancestor; the D1 notes): stand. Changing the damage propagation is upstream
     design work with behaviour risk (anonymous blocks, inline roots): not done.
  6. **Paint** visits every child of a visible container to cull it: 0.6 ms (list) to 2.3 ms
     (table) per frame at 10,000 rows (recording scene; 70–115 commands). Blitz repaints the
     scene each frame by design; skipping off-screen children without visiting them needs
     ordering guarantees a general box tree lacks: stands.
  7. **Mount** 160–360 ms and about 120 MB at 10,000 rows: not a local change (D2).
  8. Idle: no frames (the loop waits), and an idle redraw costs 0.01–0.03 ms of resolve.
     Roc and the engine: below 1 ms per update in both apps; no engine defect seen (see
     follow-ups).

- **Fixes.**
  - **Blitz 0040** (+40 −6): a marker is kept when its text, the item's style object
    (`Arc::ptr_eq`, the Arc held) and the document's inline generation (fonts, scale) are those
    it was built from. Edits app at 10,000 rows: resolve after a one-row change **30.2–32.2 →
    6.8–9.2 ms** (construction 26.6–28.6 → 1.8–2.3 ms). Test `list_markers_follow_the_change`:
    a text, class or `style` change of one item of 10,000 builds at most 2 markers (0, 1, 1, 0);
    an insert builds the 5,000 renumbered ones; **without 0040 it fails** (10,000 built).
    `incremental_matches_fresh` gained the ordered-list shape (boxes, texts, pixels).
  - **Blitz 0041** (+27 −2) and **the window's frame gate** (`a11y.rs` `needs_tree`,
    `event_may_change_tree`, `A11y::frame`; `window.rs` `a11y_stale`): `has_changes` is also set
    by a scroll, a re-rounded box, a changed transform and a changed `visibility`; the window
    sends the tree when `has_changes` or a host reason (ops applied: listeners behind the Click
    action; an input event other than a plain pointer move or a wheel step: text fields and
    checkboxes change inside Blitz; an action; a new title). A frame that only restyles colours,
    an idle redraw, a paint-only animation frame now build nothing: **a hover frame at 10,000
    rows 26–28 ms (list) / 46 ms (document) / 37 ms (table) of tree → 0**. A text change, a
    swap, an append, a scroll and a key still build it whole (item 1 stays open, below).
    Test `a11y_tree_follows_the_change`: idle and colour-only hovers leave the tree; a hover
    transform, a hover `visibility: hidden` and leaving it, a scroll and a resize mark it;
    **without 0041 it fails** ("a hover that transforms a box left the tree"). The gate's logic
    is in `needs_tree`; replacing it by `true` fails the colour-only asserts.
  - **Blitz 0039** (+57): test support (`styled`, `style_traversed`, `markers_built`,
    `phase_us` in `ResolveStats`).

- **The incremental AccessKit tree (stopped on, large).** The remaining cost of item 1: any DOM
  change, scroll or key while a screen reader listens builds the whole tree (25 ms at 10,000
  list rows, 45 ms for a 10,000-paragraph page, 75 ms for the edits app). Options:
  (a) **Host diff** (about 80 lines): build in full, send only the nodes that differ from the
  last tree. Saves the adapter's and AT-SPI's work, keeps the O(n) build. Small gain.
  (b) **Dirty tracking in Blitz, absolute bounds** (Blitz patch about 250 lines, host 60, an
  equivalence test about 150): Blitz keeps the set of nodes whose tree data changed (mutator:
  the node and its ancestors, for names from content; focus; text editors; restyled elements;
  re-rounded boxes and inline roots with their inline descendants; scroll containers and their
  subtrees; changed transforms with their subtrees; nodes with `aria-labelledby`/`describedby`
  /`activedescendant` always) and builds a `TreeUpdate` of those only. DOM changes and typing
  become O(change); a scroll stays O(subtree) (every descendant's bounds move).
  (c) **(b) plus relative bounds** (about 80 lines more): each node's `transform` is its offset
  from its parent's content origin (minus the parent's scroll), its bounds `(scroll, scroll +
  size)`; a scroll changes one node, a move changes only the moved boxes. Equivalence test: an
  `accesskit_consumer::Tree` fed the incremental updates equals one fed a fresh build (roles,
  names, values, children, absolute boxes) after random text, class, display, insert, remove,
  move, scroll, hover, focus and typing steps. **Recommendation: (c)**, as a Blitz patch beside
  0010–0014 (ours), in its own queue item; it is the dominant cost of a large document for
  screen-reader users.

- **Decisions under the rule.** Defects fixed: 2 (0040), 1 in part (0041 and the gate).
  Defect, large, stopped: the incremental tree (options above). Not defects (Blitz's or Taffy's
  algorithm, as browsers do, or a constant factor only): table grid relayout, per-sibling
  passes, hit testing, paint's child walk, the mount. The construction half of a table cell
  change and the re-collection of a container's children come from one Blitz design choice
  (construction damage propagated to all ancestors), an upstream design change: recorded in
  the patches README "Not patched".

- **Deviations.** (1) No profiler (perf events not allowed for this user): phase timers in
  0039 and the host. (2) The app step time includes the harness's selector lookup (about 22 ms
  at 10,000 rows) and Blitz's event handling; Roc and the engine are timed alone
  (`ui::ENGINE_NS`). (3) The long text page is the frame bench's 10,000-paragraph document and
  the edits app (a scrolling page), not a new example. (4) The before numbers of the apps come
  from the same host without 0040 and 0041 (patches applied in a worktree).

- **Follow-ups.** The incremental AccessKit tree (options (a)–(c), recommend (c)). For the boink
  session: no engine cost grew with the document in these runs (0.04–0.4 ms per edits step at
  10,000 rows, 2–11 hole calls; biglist's 0.8–1.0 ms is its `status` counting all rows in Roc,
  app code). The harness renders the whole view for the render law after every step (about
  80 ms at 10,000 rows; a harness cost, a window only under `--boink-check`).

### Q5a and Q5b: the incremental AccessKit tree, biglist clicks (2026-11-24)

- **Q5b, root cause: the script.** `click "#list .done" @2..@4` in `tests/blitz/perf/q5-biglist.txt`
  picks the n-th match of `#list .done`. After the first click the row's class is `row done`
  (`BigList.roc`), so the row itself matches `.done`: the matches become [cb0, cb1, row2, cb2,
  ...], `@3` clicks cb2 again (`change "false"`) and `@4` checks cb4. Reproduced at 1,000 and
  10,000 rows (status 1, 0, 1 done; the harness's hit check passed each time: no host, Blitz or
  app bug). Fix: `#list input.done`, and the script checks the status after the first and third
  click and `checked @3` (both sizes pass).
- **Q5a, Blitz 0042** (option (c) of "Q5"). `accessibility_update` gives the whole tree once,
  then the nodes whose data changed, each complete, with the parent when its children changed.
  The document records changes once a tree exists (`a11y_changes.rs`): mutator (attribute: the
  node; text or child list: the node, ancestors named from content, a `<label>`'s controls;
  inserted or moved node: its subtree; removed `<label for>`: its control), style traversal
  (`display`/`visibility` changed: subtree and parent, replacing 0041's flag), layout (unrounded
  box moved or resized; anonymous box: its boxes; inline root laid out: its inline boxes),
  transforms (subtree), scrolls (the node; viewport: root element), disabled state, the default
  actions of input events (editor, checkbox, radio group), focus. Nodes naming others
  (`aria-labelledby`, `-describedby`, `-activedescendant`) are built each update; an
  absolutely positioned or fixed box when a box between it and its containing block changed.
  Boxes: a node's `transform` is the offset of its coordinate space (border box corner minus
  scroll offset) from the nearest ancestor with a box, its `bounds` its border box there
  (reworks 0011). The host (`a11y.rs`) sends the update after a gated frame (`needs_tree` also
  asks `has_accessibility_changes`), the whole tree on `InitialTreeRequested`, stops Blitz
  recording on deactivation, adds the window node when the title changes, and marks a node
  whose listeners change (`mark_accessibility_node`, the Click action).
- **Tests.** `perf::tests::a11y_updates::a11y_updates_match_the_whole_tree` (the gate): an
  `accesskit_consumer::Tree` fed the updates equals one built from the whole tree after each of
  60 seeded steps (1–3 random changes each: insert, remove, move, text, class, `display: none`,
  `style`, role, `aria-label`, `aria-labelledby`, label text and `for`, hover transform and
  hidden children, absolute and fixed children, wheel scroll, focus, typing and caret moves,
  hover, a checkbox click, `tabindex`), six documents of 1,000+ nodes (list, page, table,
  ordered list); nodes, data and children equal, boxes within 0.05 px (client rects snap to
  1/64 px); the consumer also enforces AccessKit's rules (no orphan, no unknown child).
  `a11y_updates_follow_the_change` (10,000 rows, 50,000 nodes): idle sends nothing, a row's
  text or class at most 6 nodes, a scroll exactly the list, a key the field and its text run,
  a swap at most 16. Remove checks (each a mutant of 0042, each fails a test): no names from
  content, no inline boxes, no out-of-flow rule, no event marks, no inserted subtrees, no child
  list marks, no display/visibility marks, absolute bounds, the whole tree each update.
  `a11y_tree_follows_the_change` and the other host tests pass.
- **Numbers** (release, load 5–6; `frame_bench` medians: update sent / whole tree built in the
  same run, nodes sent; "before" is the whole tree of the Q5 table):

  | 10,000 rows | Text | Swap | Append | Scroll | Type | Whole (Q5 before) |
  |---|---|---|---|---|---|---|
  | List | 0.011 ms (3) | 0.091 (13) | 0.090 (8) | 0.083 (1) | 0.008 (2) | 15.6–17.1 (24–27) |
  | Document | 0.016 (4) | 0.119 (15) | 0.110 (11) | 0.006 (1) | 0.009 (2) | 31.4–32.1 (44–47) |
  | Table | 0.022 (4) | 0.282 (17) | 0.240 (10) | 0.009 (1) | 0.013 (2) | 16.4–20.6 (37–38) |
  | Ordered list | 0.016 (4) | 0.109 (13) | 0.100 (10) | 0.005 (1) | 0.008 (2) | 19.0–19.6 (26–28) |

  At 1,000 rows: 0.002–0.03 ms against 1.0–2.8 ms whole. Apps (`BOINK_UI_TIMES`, 10,000 rows):
  edits update/swap/append 0.04–0.13 ms (22–33 nodes), a wheel step 0.006–0.010 ms (1 node),
  hovers 0 nodes, whole tree 45–47 ms (61–81 in Q5); biglist click 0.019 ms (4 nodes), key
  0.015 ms (2–3), wheel 0.095 ms (1 node: the list, whose node lists its 10,000 children),
  whole 33–36 ms (41–60). The whole tree itself got faster (one stack walk of the nodes in
  the tree, no map of builders).
- **Deviations.** (1) Size: the Blitz patch is +564 −132 against about 410 estimated (about
  300 lines of it move the builder of 0010–0024 into one node at a time); host +80, tests
  +260. Not stopped at (b): (c) was complete and passes the gate. (2) An element with no box
  of its own (`display: contents`, SVG children, an inline with no fragment) now has no bounds;
  0011 gave it a box at its containing block's corner. (3) The gate compares with the whole
  tree of the same document (`incremental_matches_fresh` covers the document itself), boxes
  to 0.05 px. (4) Blitz's `has_changes` (0041) stays for Blitz's own shell, which still builds
  whole trees.
- **Follow-ups.** (1) Our 0012 names a control with an `id` by a `label[for]` query over the
  whole document, now run each time such a control is sent (a key typed in an `<input id>`):
  O(document) per key, not measured; an index of labels by `for` would remove it. (2) A node
  lists all its children (AccessKit), so a scroll or a child change of a 10,000-child list
  sends 10,000 ids (0.1 ms). (3) An insert at the top of a long list moves, so sends, every
  row below it (layout, not tracking).

### Q12: the W6 migration (WRITES W6; 2026-11-24)

Desktop work queue item Q12, the desktop side of shared step W6 (29f8322..788231a, boink
0.13.0), with the boink session's replacement list (`CHANGELOG.md`, "W6").

- **The desktop had nothing left of the removed forms in code.** No desktop app, test,
  example or `packages/ui` used `on_at`, `on_input_at`, `on_click_at`, `.quiet()`,
  `focus_keyed`, `focus_shared`, `focus_with`, `each_shared` or Html's `each_*_eq` at
  3fd35de (the Ui labels came with Q11; W6 step 4 migrated the shared examples), so every
  desktop app builds on master unchanged. `packages/ui` needs nothing more.
- **Comments and docs** now name the new forms (or say the old one was removed in W6):
  `tests/blitz/sets/labels.roc` (op 7 `n` 0 is a keyed scope), `host/src/uiscript.rs`
  (the broken-promise kinds: read set or item label, `on_select` or shape hint, keyed
  scope, gate), `scripts/blitz.sh` (the labels probe), `docs/gpu/DESIGN.md` (Html notes;
  the `Dvui` forms stay, DVUI is frozen), `comparison-terracotta-roc-gui.md` (a W6 note
  and the "Ours" cells), `improve-C-effects-tooling.md`, and this file ("Next phase and
  the queue of next work", "Sets and dev mode", "Q11 and the Ui labels").
- **The engine.** `platforms/blitz/engine/engine.zig`: `hint_quiet` is "on_select", as
  on the web host (with sets, only `on_select` keeps the quiet bit, `setsMode`). The
  desktop engine is `hostlib/engine` built by `host/build.rs` with sets on, so it compiles
  with W6's `compile.zig`. Checked on the desktop: item labels (below; the check host's
  "item label" line fires on a mutant); an unlabelled `each_with` keeps its fingerprint
  (the ticker as is: 233 calls, the same as before W6, root writes 11 calls) and a
  labelled one calls none (the ticker under a pair scope: root writes 10).
- **Item labels on the desktop** (`examples/blitz/todos_l3/todos.roc`): the toggle has
  `.writes("[].done")` (`todos[].done`: `done` is not in the key `t.id`, and the list is
  not derived). A toggle calls 9 holes, was 10 (no keys hole for the todos); m3/todos
  145 -> 142 calls. New gate in `scripts/blitz.sh sets`: a mutant whose toggle also
  renames its todo fails m3/todos with `broken promise: item label: the "change" handler,
  whose labels keep the lists of their items (todos[].done), changed one: a key of an
  each changed from "t0" to "t0x"`.
- **Allocation limit re-recorded:** `m3/todos.toggle` 6 / 568 -> 5 / 480 (the keys list of
  the todos is no longer built; reason in `tests/blitz/alloc_limits.txt`). No other limit
  or expected output changed.
- **The ticker** (`tests/blitz/sched/apps/ticker.roc`, `BOINK_SCRIPT_CALLS=1`, seed 0, the
  golden unchanged in every case). Before W6 (3fd35de): 233 calls; with the pair scope
  alone 310 (Q11's number, measured again on the 3fd35de engine). On master as is
  (unlabelled `each_with`, fingerprint kept): 233. With the replacement list's form,
  `Html.scope("exchanges|shared", each_with(...))` and `Html.scope("@local", ...)` around
  the on/off button and around the `show` of the feed task: **286**, so the gate (at most
  233) fails and the form is **not applied** (a comment at the `each_with` says why). Per
  step: a write of a feed task (the status, a quote, a snapshot `fill`, the defer) calls
  10 holes, against 7 with the fingerprint; root writes (add, remove) 10 against 11. The
  `@local` scope narrows the button's handler but not the task's writes: the feed task is
  an `Html.task` node, a subscription, and a task started by a subscription keeps the
  write set "all" (`boink_engine_act_writes` returns ALL when `a.sub`; on the web host the
  same rule is `runActs`'s `if (sub) ACT_DEPS = ALL` in `hostlib/engine/engine.zig`).
  examples/shared_l3's "later" narrows because it is a handler's reply (`Handler.reply`).
  A probe (not kept) that returned the subscription's own set (`t.subs[a.index].deps`,
  which W6 already scopes to `@local`, `compile_html_test.zig`) gave **202** calls (task
  writes 6, root writes 10), lawful, the golden unchanged, and the ticker as is still
  233. For the boink session: a task node's writes should keep its subscription's set, in
  the engine (`runActs`) and in the desktop adapter together; then the ticker takes the W6
  form.
- **Q12a** (2026-11-24, after the engine's 6a6a386: a task or reply started by a
  subscription writes the subscription's set): `boink_engine_act_writes` returns
  `t.subs[a.index].deps` for a subscription, and the ticker has the W6 form (pair scope,
  `@local` around the button and the feed task's `show`): **202** hole calls, the golden
  unchanged. Gate: `SCHED_CALLS=("ticker 233")` in `scripts/blitz.sh sched` runs the
  ticker once with `BOINK_SCRIPT_CALLS=1`; with the adapter returning ALL for a subscription
  it fails with 286 calls.
- **Hole calls before (3fd35de) -> after (master with Q12)**, every output unchanged:
  m3/todos 145 -> 142 (the item label; 145 on master before it), m5/ui-select 2,700,
  ui-menu 1,710, ui-dialog 2,683, ui-slider 9,546, ui-tree 1,738, ui-table 2,099, ui-look
  3,321 (all unchanged: the Ui widgets were labelled by Q11), the ticker 233 -> 233. The
  sets tests unchanged: TodoMVC template 743 -> 520 with sets, scopes 304 -> 112 (reply and
  task write steps 60 -> 17), the edit reports per click (swap 403 -> 2, ..., past 419,
  twostep 424) and their allocations. Measured on the 3fd35de tree with its engine object
  linked into this host's `libhost.a` (the adapter and the host's engine interface did not
  change between them).
- **CI** (one step at a time, capped, `CI_TIMEOUT=1500`, in this checkout with Q5a's
  uncommitted host edits): blitz-test pass (288 s), blitz-window, blitz-windows,
  blitz-dev-window, blitz-a11y (AT-SPI: counter 5 nodes, todos 10, widgets 70, windows
  19), blitz-cross (4 built), blitz-release-smoke and e2e-web (52/52) pass.

### Q5c and Q12b: the label index, todos' header (2026-11-24)

Desktop work queue items Q5c and Q12b.

- **Q5c, patch rule.** A perf defect in our own 0012 (work that grows with the document for
  a local change): `accessible_name` ran `query_selector("label[for=\"id\"]")` for every
  input, textarea or select with an id that was built, a walk of the document in tree order
  up to the label. Since 0042 that walk was the whole AccessKit cost of a key typed in such
  a field.
- **Measurement** (release; `tests/blitz/perf/q5c.sh`: the app `tests/blitz/perf/q5c.roc`,
  a `<label for>` and its field below 10,000 rows, with `BOINK_UI_TIMES=1`, and the frame bench
  with `BOINK_PERF_FIELD=labelled`, the field and its label after the rows; load 2–6). The
  AccessKit update after one key:

  | 10,000 rows | Before | After | Without a label (Q5a) |
  |---|---|---|---|
  | App q5c (20,025 DOM nodes) | 10.4–10.8 ms (3 nodes) | 0.013–0.024 ms (4 nodes) | |
  | Frame bench List (50,033) | 14.2 ms | 0.017 ms | 0.008 |
  | Document (60,034) | 14.5 ms | 0.014 ms | 0.009 |
  | Table (70,037) | 14.7 ms | 0.012 ms | 0.013 |
  | Ordered list (50,033) | 13.0 ms | 0.012 ms | 0.008 |

  At 1,000 rows 0.17–0.18 ms → 0.002–0.010 ms. The cost depends on where the label is: with
  the label above the rows (the first app layout) the search stopped early (0.03 ms). The
  whole tree also got faster (the app's 16.4–17.3 → 6.1–6.7 ms: it ran the same search).
  The extra node after the fix is the label itself: since the 0042 amendment below, the
  anonymous block around the inline label and field marks both when the field's line is
  laid out again. The app's view puts the list in `Html.scope("rows", ...)`, so a key calls
  2 holes (10,003 without it).
- **Blitz 0044** (+94 −18, 5 files): the document keeps `labels_by_for` (the `<label>`
  elements in it by non-empty `for`), updated beside the id map (subtree inserted or
  removed, `for` set or cleared); `label_for(id)` gives the first label in tree order
  (`compare_document_order` among the labels with that `for`). A label's change (`for`,
  text, insert, remove) marks every element with the id it names, not only the first.
  An id with a quote or a backslash, which 0012's selector skipped, now finds its label.
  New patch after 0042, not folded into 0012: 0012's line was rewritten by 0042, and the
  index touches the mutator next to 0042's hooks.
- **Blitz 0043** (+25, 3 files): `blitz_dom::dom_steps()`, the `first_child` and
  `next_sibling` calls made through Stylo's `TNode` on this thread (a thread-local, with
  `resolve-stats`): the count of what `query_selector` walks.
- **0042 amended** (+5): an anonymous block that moves marked the elements in its layout
  children, which an inline root does not have; it now also marks its `children` (the
  wrapped inline elements). Before, an inline element among block siblings (a `<label>`
  between rows) kept its old box after a row was inserted above it. Found by the new label
  steps of the gate (List seed 1 step 10); test `a11y_inline_box_beside_blocks_moves`.
- **Tests** (`platforms/blitz/host/src/perf.rs`). `a11y_updates_match_the_whole_tree`
  gained label steps (a quarter of the steps): a label added before the form's label, at
  the form's end or before a row, or removed; a label's `for` (`f1`, `f2`, `x`, ``) or text;
  the text field's or the checkbox's id (so two controls share an id at times); after each
  step each control's name equals the text of the label `query_selector` finds.
  `a11y_label_lookup_walks_no_document` (10,000 rows, 50,033 nodes): three keys in the
  labelled field each send the field named "Field" and take fewer than 100 DOM steps.
  **Remove-the-fix checks**, each fails a test: without 0044 (100,018 DOM steps;
  the gate also fails: a second control with the id kept its old name), without the 0042
  amendment (the new test and the gate), a label's change marking only the first control
  (the gate), `label_for` giving the last label (the name check), a `for` set but not
  indexed (the name check). The other a11y and perf tests pass.
- **Q12b.** `tools/roc/roc fmt examples/blitz/todos_l3/todos.roc` changed only the header's export
  order (`[Model, init!, view, keep]` → `[Model, init!, keep, view]`); `fmt --check` passes.
- **Deviations.** (1) Two patches, not one: the counter is test support, separate as 0015
  and 0039, so dropping 0044 alone is the remove-the-fix check. (2) 0042 was amended (and
  0043, 0044 regenerated after it) for the inline-box bug the new steps found. (3) The
  gate resolves right after removing a label: a pointer move before that resolve panics in
  upstream Blitz (queued as Q5d). (4) New files `tests/blitz/perf/q5c.roc`, `q5c.txt`,
  `q5c.sh`; the frame bench reads `BOINK_PERF_FIELD`.
- **CI** (one step at a time, capped, in the shared lock, `CI_TIMEOUT=1500`): blitz-test
  (285 s), blitz-window, blitz-windows, blitz-dev-window, blitz-a11y (AT-SPI: counter
  5 nodes, todos 10, widgets 70, windows 19), blitz-cross (4 built) and
  blitz-release-smoke pass. The patches README's upstream Blitz checks: the same results as
  before (blitz-tests 475 passed, the same 2 failed; blitz-dom 131 passed, the same 1 failed;
  blitz-paint 12; no code warnings).

### Q8e to Q5d: animation semantics, the parity test, a crash (2026-11-24)

Desktop work queue items Q15, Q14, Q8e, Q8f, Q8g and Q5d.

- **Q15.** `zig/boink/src/lsp_analyze.zig:761`: the event completion detail reads "modes
  `|shape |full`". `zig build boink-lsp-test`: the completion tests pass; 2 hover tests fail
  that this line does not touch (they want the hover `click, quiet` and `rows.count`; the
  server gives `click, no list` and `rows[].count`): the boink session's.
- **Q8e, patch rule.** Bugs against the spec. Blitz 0045: `get_animations` without
  `subtree` leaves out pseudo-elements (Web Animations 1 §6.8, "the relevant animations
  for target"), and lists a finished animation whose fill is `forwards` or `both`
  (§4.6.7: relevant if "current or in effect"), state `Finished`. The new test found a
  second bug under it: Servo-mode Stylo dropped every finished animation, so a forwards
  fill went at the next restyle of its element (any class change; opacity back to the
  base value). Stylo 0008 keeps such an animation (CSS Animations 1 `forwards`: "the
  animation will apply the property values for the time the animation ended"), and 0045
  does not restyle on each resolve an element whose animations are all finished. The
  harness's `expect animations` counts the relevant ones, as `getAnimations().length` in
  the web runner (so a finished fill counts); the host's own wait for Blitz's real-time
  animations (`uiscript.rs` `finish_blitz_animations`) already counted only pending and
  running ones. A4's end check must do the same (`docs/ANIMATION_DESIGN.md` 8.2.4).
- **Q8f, patch rule.** A bug against the spec. Blitz 0046 sorts the events of a resolve by
  scheduled event time, then by composite order (transitions before animations, owning
  elements in tree order with their pseudo-elements after them, then transition
  generation and property name, or the position in `animation-name`), Web Animations 1
  §4.4 step 6, CSS Transitions 2 §4.1, CSS Animations 2 §2.2. `get_animations` returns the
  same order. In `parity/anim/anim_starting` the desktop now gives s1, s2, s3, then a1 (the
  spec's order; Chromium puts the `::before` events first, 8.2.3).
- **Q8g.** The router gives a transition or animation event its property or animation
  name, then " ::before" or " ::after" (`router.rs` `anim_data`), the data of `runtime.js`
  since 0885c66.
- **Q14.** `tests/parity/anim/`: one set of `anim_*.txt` for both hosts (the web copies'
  extra lines merged: the `#all` logs, `expect entry`, the Q8e counts), `anim_blitz.roc`
  and `anim_web.roc` (the same app; only the platform line differs; a wrapper per animated
  element logs the eight event kinds into `#all`), `anim_tw.css` and its input. The
  desktop runs them as `parity/anim/anim_*` in `blitz-test` (`scripts/blitz.sh`
  `script_of`: a name under `parity/` is under `tests/`); `tests/blitz/queue/anim*` are
  gone, and the window's animation check builds `anim_blitz.roc`. The harness learned
  `expect entry SEL "t"` (one entry of a ", "-joined log) and skips a line `web: STEP`.
  After Q8e, Q8f and Q8g no line needs a host prefix: every value, count and log is the
  same string on both hosts; `anim_starting` checks entries of `#all` (the in-frame order
  differs in Chromium). The web runner's paths are the boink session's.
- **Q5d, patch rule.** A crash in upstream code. The window can deliver an event between op
  apply and resolve: `ui::deliver` applies the pending ops and dispatches the event at
  once, and an update from a timer, a task or a queued event applies ops in
  `about_to_wait` while the resolve waits for the redraw, which winit delivers after input
  events. Blitz 0047: `inline_fragment_boxes` skips a glyph run of a dropped node (it
  walked up with `Node::with`); upstream's hit test already skips dropped nodes for this
  gap (`hit_test_dropped_nodes.rs`). The resolve after a label removal in `perf.rs` is
  removed.
- **Remove-the-fix checks** (each fails a test):

| Fix removed | What fails |
|---|---|
| Stylo 0008 | blitz-tests `a_forwards_fill_survives_a_later_restyle` (opacity 0.3, want 1), `get_animations_keeps_a_finished_animation_that_fills` (0, want 1) |
| 0045 pseudo-element half (mutant) | blitz-tests `get_animations_leaves_out_pseudo_elements_without_subtree` |
| 0045 finished half (mutant) | blitz-tests `get_animations_keeps_a_finished_animation_that_fills` |
| Blitz 0046 | blitz-tests `transition_events_come_before_animation_events_of_the_same_time`, `events_sort_by_their_scheduled_time_first`, `events_of_one_time_follow_tree_order_not_node_ids`, `a_pseudo_element_comes_after_its_element` |
| Blitz 0047 | blitz-tests `inline_rects_skip_dropped_nodes` panics in `Node::with` (`node.rs`) |
| Q8g (`anim_data` gives "", mutant) | `parity/anim/anim_clock` and `anim_mix`: the `expect entry` and `expect text #all` lines (the log has "t1 transitionend " for "t1 transitionend opacity") |

- **Upstream checks** (the Blitz dev checkout with the patched Stylo): `cargo test -p
  blitz-tests --test all` 483 passed and the same 2 failed (`inline_svg_restyle`), with the 7
  new tests; `blitz-dom` 131 passed and the same 1 failed; `blitz-paint` 12 passed; `cargo
  check` with `writing-mode,resolve-stats`: no code warnings.
- **CI** (one step at a time, capped, in the shared lock, `CI_TIMEOUT=1500`, in a clean
  worktree of HEAD with these changes: the boink session's uncommitted engine edits did not
  build at the time): blitz-test (663 s; `ui` 60 passed, with the six `parity/anim/*`),
  blitz-windows, blitz-dev-window, blitz-cross (4 built) and blitz-release-smoke
  pass. blitz-window and blitz-a11y failed once at load average 9 (todos: 11 frames in
  the idle 3 s; the widgets combo box did not take the focus) and passed when run again at
  load 2 to 5: flakes under load, not these changes (no animation in todos or
  `packages/ui`).
- **Deviations.** (1) Stylo 0008 is a second fix under Q8e, found by its test. (2)
  `expect animations` counts all relevant animations (the web runner's
  `getAnimations().length`), not only the unfinished ones as the row said: one set of
  scripts needs one meaning; the host's own wait counts only pending and running ones. (3)
  The `web:` prefix is in the harness but no script needs it. (4) Q5d is fixed in Blitz;
  the host still dispatches before a resolve (as upstream Blitz does).

### D4e on the desktop: the template TodoMVC keeps its todos (2026-11-24)

`docs/DEV-MODEL-KEEP.md` row D4e, the desktop half. No host or engine change: level 3 of D4c
on a template app whose source has no `keep`.

| Part | As built |
|---|---|
| Staging | `tests/blitz/dev/run.sh --keep-stage DIR`: before each build the loop copies the app directory's files to DIR (a sibling, so the header's paths hold) and gives the app `keep` with `tests/blitz/dev/keep_stage.zig`, which calls boink's `keep.zig` (`exposes`, `defines`, `add`): the same lines as `boink build --dev-keep`. The state stays in `<app dir>/.boink/<app>/` |
| Flavor | `scripts/blitz.sh build` chooses `ops_keep` from the copy's header |
| Test | `run.sh --selftest-keep-tpl` (in `keep_test`): build 1 types 3 todos, 500x400; a handler edit in `TodoMvc.boink` (`.destroy` completes its todo): `model kept`, `window main restored at 500x400`, the new handler runs (2 left); `next_id` renamed: `model not kept: InvalidJson("Missing field: next_n")` and the notice; the user's `app.roc` unchanged |
| Revert check | The copy staged without `keep` (the `ops` flavor): build 1 says `model not saved: no keep`, build 2 starts with no todos, its script fails (`count of .todo-list li: 0, expected 3`), the test fails |

Follow-ups: (1) boink's `keepPlan` knows only `platforms/web/main.roc` and `gates.roc`; the
desktop needs it to choose `platforms/blitz/ops_keep.roc` (or `keep.roc` for an app with
no `ops`) and, with `--replace-dep ... ops_dev.roc`, `ops_keep_dev.roc`. Then `boink dev
--host=blitz` takes the place of the loop and `--keep-stage`, and the test gets that path
as one more run. (2) No real-window case: nothing is injected, and TodoMVC's `init!` gives
the same todos fresh or kept from its arguments; the headless loop and `keep_window` (todos)
cover the window path.

### Q3g: the sweep of smaller gaps (2026-11-24)

Desktop work queue item Q3g: the six gaps left by 0028–0032, each checked against the patch
rule first. Three Blitz patches (0048–0050, patches README), 16 Blitz tests, no host change.

| Item | Spec | Blitz before | Decision |
|---|---|---|---|
| 1 Focusability | HTML [focusable area](https://html.spec.whatwg.org/multipage/interaction.html#focusable-area): "the element is not inert"; "the element is either being rendered, delegating its rendering to its children, or being used as relevant canvas fallback content". HTML inert: "Hit-testing must act as if the 'pointer-events' CSS property were set to 'none'." CSS Display 4 §5: invisible boxes "are removed from navigation (similar to display: none)". WPT `focus-fixup-rule-one-no-dialogs.html` expects the fixup for `hidden` and `visibility: hidden` | neither checked; no `inert` | bug and missing feature: 0050 |
| 2 Backdrop-filter outset | CSS Color 4 `opacity` (the element blended as a whole); Filter Effects 1 `filter`; WPT `backdrop-filter-box-shadow.html`: the backdrop filter stays out of the shadow area. Filter Effects 2 (FPWD, no consensus) is silent on outlines and shadows | the outline and shadow of a `backdrop-filter` box drawn without its opacity and filter | bug: 0048 |
| 3 Shadow-only cull | (a cull is an optimization: it must not hide what paints; CSS Backgrounds 3 paints outer shadows outside the border box, CSS UI 4 the outline) | culled by the border box and overflow; a zero-area clipping box skipped | bug: 0048 |
| 4 Root `overflow` damage | CSS Overflow 3 §3.1.4 (used `overflow: visible` on the source element) | measured: the body is laid out again (root `hidden`, `clip`, `contain: paint`, back to `visible`: the child's margin follows each time) | not a bug: dropped; 0029's note was wrong (patches README corrected) |
| 5 Viewport scrollbars | CSS Overflow 3: a scrolling mechanism for `auto` and `scroll`; for `scroll` "if the user agent uses a scrolling mechanism that is visible on the screen ... that mechanism should be displayed" | the viewport scrolls by wheel, keys and touch; Blitz's visible mechanism (overlay thumbs per box) is behind its `scrollbars` feature, which the host does not enable | missing feature of an opt-in feature, over the size limit: row Q3h (design below) |
| 6 `clip-path` hit testing | [CSS Masking 1](https://drafts.csswg.org/css-masking-1/) §1.1: "Clipping does affect hit testing; there are no hits outside the clip region, only inside"; §5.1: "pointer-events must not be dispatched on the clipped-out (non-visible) regions of a shape" | not hit-tested | missing feature: 0049 |

- **1 (0050).** `Node::is_inert`, `Node::is_rendered_for_focus` (styles; no `display: none`
  on the node or an ancestor; `visibility: visible`; `display: contents` counts) and
  `Node::can_take_focus`, checked by `set_focus_to`, Tab, click focusing and the focus
  fixup. Stale styles: the host applies ops and then focuses before the next `resolve`
  (`ui.rs` `focus_node`, `apply_focus`), so an app that shows a dialog and focuses its field
  in one update would be refused. Browsers update styles before the focusing steps; so does
  `update_styles_for_focus` (a style pass at the time of the last one, only when a restyle
  is pending). The fixup also runs after the style pass of `resolve`, so a focused element
  hidden by a style change loses the focus with `blur` and `focusout` (the host dispatches
  them as it does the animation events of a resolve, `run_queued_events`). An inert element
  and its text are not hit; the AccessKit Focus action leaves out inert nodes. Size: code
  +118 −12, test +117. Limits: `inert` does not yet change selection, editing or the
  AccessKit tree; no modal dialogs (upstream).
- **2 and 3 (0048).** With a `backdrop-filter` the outset now has a layer of its own with the
  element's opacity and filter; the backdrop filter stays in the border box. The cull and
  the zero-area test take `outset_ink_rect` (a free function of the styles). Neither
  renderer here applies filters (`anyrender_vello` and `anyrender_vello_cpu` ignore them,
  probe 2026-11-24), so only the opacity half has a test. Size: code +56 −23, test +95.
- **4 (dropped).** A probe test without a patch: `html { overflow: hidden | clip }` and
  `contain: paint` set and removed at run time, the body's child margin collapses or not as
  the propagation says each time. The patch made for it (damage of both elements when the
  propagation source moves) was removed.
- **5 (Q3h, design).** (a) Geometry: `BaseDocument::viewport_scrollbar_thumb(axis)` from the
  viewport's scroll range (`scrolling.rs`) and the viewport size, with the thumb math of
  `Node::scrollbar_thumb` moved to a shared function; shown per `viewport_overflow()`
  (`scroll`, or `auto` with overflow) and the root's `scrollbar-width` and
  `scrollbar-color` (CSS Scrollbars 1: on the root they apply to the viewport). (b) Paint:
  `paint_scene` draws them after the root, unscrolled, on top; `draw_scrollbars` takes the
  geometry. (c) Input: `ScrollbarRef` gets a viewport target; `hit` tests the viewport thumbs
  first; the drag in `events/pointer.rs` scrolls the viewport. (d) Fade: viewport scrolls
  record activity in `scrollbar_activity` under the root's id. About 200 lines of code and
  120 of tests. It shows nothing in our apps until the host enables `scrollbars`, which also
  shows the thumbs of every scroll container: a decision of its own.
- **6 (0049).** The basic-shape code moves from blitz-paint to `blitz-dom/src/clip_path.rs`
  (`clip_path_shape(style, layout)`, CSS pixels from the layout); `hit_inner` returns no hit
  outside the shape, for the element, its descendants and the boxes its stacking context
  paints. Size: code +31 and the move (+457 −442), test +54.
- **Remove-the-fix checks** (2026-11-24; each patch's code reversed in the dev checkout, its
  tests kept):

| Fix removed | What fails |
|---|---|
| 0048 | blitz-tests `outset_ink`: `shadow_alone_in_view_is_painted`, `outline_alone_in_view_is_painted`, `shadow_of_an_empty_clipping_box_is_painted`, `backdrop_filter_box_shadow_takes_its_opacity` (2 guards pass) |
| 0049 | blitz-tests `clip_path_hit`: `circle_clip_path_is_hit_tested`, `inset_clip_path_is_hit_tested` (1 guard passes) |
| 0050 | blitz-tests `focus_rendered_inert`: focus from code, Tab, `inert` set while focused, hidden while focused, the inert cover (2 guards pass: `display: contents`, show and focus in one update) |

- **Upstream checks** (patches README; the dev checkout with the patched Stylo and the
  `fontique` line): `cargo test -p blitz-tests --test all` 499 passed and the same 2 failed
  (`inline_svg_restyle`), with the 16 new tests; `blitz-dom` 131 passed and the same 1 failed
  (`hover_styles_apply_and_clear`); `blitz-paint` 12 passed; `cargo check` of `blitz-dom`
  (with `writing-mode,resolve-stats`), `blitz-paint`, `blitz-shell`, `dioxus-native-dom`,
  `blitz-vibey-script`: no code warnings (manifest lints only, upstream's).
- **CI** (`CI_TIMEOUT=1500`, one step at a time in the shared lock, in the work tree):
  blitz-test 385 s (`ui` 60 of 60, `queue/focus`, `m3/tabbing`, `m5/ui-dialog` among them),
  blitz-window 37 s, blitz-windows 6 s, blitz-dev-window 41 s, blitz-a11y 17 s
  (AT-SPI: counter 5 nodes, todos 10, widgets 70, windows 19), blitz-cross 104 s (4
  built), blitz-release-smoke 164 s: all pass. `packages/ui` is unchanged, so `e2e-web`
  was not run.
- **Deviations.** (1) Item 4 was not a bug: no patch (the probe and the removed patch above).
  (2) Item 5 stopped at the design (row Q3h). (3) The filter half of item 2 has no test (no
  renderer here applies filters). (4) Item 1 adds a style pass to `set_focus_to`, Tab and
  click focusing when a restyle is pending, and a second style pass to a `resolve` whose
  fixup moves the focus.

### D3a to D3c: result (2026-11-24)

| Row | Change | Check |
|---|---|---|
| D3a | `platforms/blitz/engine/engine.zig`: DEV_OPEN, DEV_HEAP, DEV_STRS, devTrack, devMoved, devStrGone, devRemoveRoot, the adapter's devDeinit and the `if (DEV)` hooks are gone. Unmount and deinit call `E.removeRoot()`; deinit calls `E.devDeinit()` after `E.freeAllTemplates()` and before the LOWERED loop | dev specs (headless and window): 0 live Roc allocations and 0 engine heap at exit. Plain engine (zig build-lib, x86_64 ReleaseSafe): text 103,071 to 103,183 bytes, only in `boink_engine_unmount` (+43) and `boink_engine_deinit` (+62) (the `removeRoot` call); all other symbols the same size. Dev engine: text 107,695 to 109,775 bytes (other inlining after the hooks went) |
| D3b (S6) | `scripts/blitz.sh`: `flavor NAME` makes `NAME.roc` with `boink flavor -o` (axes from `--list`); `flavors` makes every row of `--list` (5 files); `flavor_of SRC [dev]` uses `--pick`. `scripts/package-blitz.sh`: the dist dev host (`--features dev`) in `targets/dev/x64glibc` with the C runtime; `ops_dev.roc`, `ops_keep_dev.roc`; no `edits_mutant.roc` (a test mutant that it copied before); the smoke builds todomvc on `ops_dev` with the SDK's `bin/boink` and swaps a dev-specs file | The 5 files equal the old python's output apart from the header (cmp); `-o` leaves an unchanged file as it is. Dist build: dev host 2 min 11 s, plain 1 min 49 s. Neither SDK host contains the build-machine path |
| D3c (a) | `host/src/dev.rs`: the watch compares the stamp and the first line of dev-specs (`specs_key`, `specs_changed`), so a new seq is a change when the stamp is the same | `specs_seq_seen` (unit) and `mark same` in `tests/blitz/dev/specs.txt`: written in place, the same length, the mtime put back (the same mtime, inode and length). With the stamp-only compare: the unit test fails, the script fails ("expected MY todos") |
| D3c (b) | `dev::painted` (from `window.rs` after each frame): `[host] dev: markup N painted X ms after dev-specs was written` (from the file's mtime to the end of the first frame after the swap); `specs_window` prints it | 30 writes to a real window (TodoMVC on ops_keep_dev): min 5.3, median 26.6, p90 50.4, max 53.3 ms; swap 548 us mean. CI window run: 33.2 and 21.2 ms. Under 100 ms: the 50 ms poll stays |
| D3c (c) | The Windows rename retry: deferred with Q7 | Note only |
| Finding | The worktree's `blitz.sh test` started with a cold Blitz and host build, so the 600 s cap came during `tests/blitz/real`. Its TERM ran the trap of `run.sh` (servers killed, work directory removed), but that trap did not exit, so the checks ran on against no servers ("Connection refused"; 641 s). Now TERM and INT exit after the clean-up, and a server that is gone stops the run with its name (`need_servers`) | TERM after 8 s: the old script went on (68 "Connection refused" lines), the new one stopped ("stopped by SIGTERM", none). A wss server killed during the run: "FAIL: the wss server is gone". Normal run: 22 checks pass |

CI (`CI_TIMEOUT=1500`, one step at a time in the shared lock, times from ci.sh inside the lock): blitz-test 373 s, blitz-window 36 s, blitz-windows 7 s, blitz-dev-window 46 s, blitz-a11y 19 s, blitz-cross 63 s (4 built), blitz-release-smoke 261 s first run (it failed on a copy error of the new step, fixed), 36 s on the rerun with the dist builds cached: all pass.

### S7: one keep path (2026-11-25)

`docs/BUILD_FLAVORS.md` S7 and 6.8. No host or engine change.

| Part | As built |
|---|---|
| Flavor | `scripts/blitz.sh` `flavor_of` adds `keep` only with `BOINK_DEV_KEEP=1`; a plain build of todos gets the plain platform (its `keep` is not called; "no keep") |
| Tests | `keep_test`, `keep_window`, `specs_window` and the loop of `tests/blitz/dev/run.sh` set `BOINK_DEV_KEEP=1` |
| D4e | `run.sh --selftest-keep-tpl` runs `boink dev --host=blitz` on a copy of `examples/blitz/todomvc` (boink stages `keep`: `on .../ops_keep_dev.roc`). Build 1 types 3 todos, 500x400. A markup edit (the h1 and the "All" link's handler, `filter = "completed"`) is level 2: no build, the 3 todos stay, the new handler runs. A code edit of `new_todo` (which `add_key` calls) is a build: `model kept`, 500x400, a new todo is "new!". `next_id` renamed: `model not kept` and the notice. The "D4e on the desktop" entry above is the history |
| Revert check | A boink whose `keep.zig` adds no `keep` (the copy builds on `ops_dev`): the test fails (see the D4e row of `docs/DEV-MODEL-KEEP.md` 8) |
| SDK | `bin/boink-build` (`platforms/blitz/sdk/boink-build`) adds `keep` only with `BOINK_DEV_KEEP=1`; the release smoke builds todos both ways (kept over a restart; plain: `model not saved: no keep`) |

### Q3h: scrollbars (2026-11-25)

Desktop work queue item Q3h. The host enables blitz-paint's `scrollbars` feature
(`platforms/blitz/host/Cargo.toml`), and Blitz patch 0051 adds the viewport's thumbs.

**Decision.** Enabling `scrollbars` accepts Blitz's own implementation: allowed by the patch
rule. What it does, checked against the specs (Blitz `6636442`, `node/scrollbar.rs`,
`render.rs` `draw_scrollbars`):

| Part | Blitz with `scrollbars` | Spec | Decision |
|---|---|---|---|
| Boxes | overlay thumbs for `scroll` and overflowing `auto`; none for `hidden`, `clip` | CSS Overflow 3 `overflow` ("if the user agent uses a scrolling mechanism that is visible on the screen ...") | accept |
| Viewport | no thumbs (it scrolls by wheel, keys, touch) | CSS Overflow 3: the viewport takes the propagated `overflow` and its scrolling mechanism | missing feature: 0051 |
| Painting | rounded thumb 10 px (6 px `thin`), 2 px margin, contrast stroke, light and dark palettes; a track only with `scrollbar-color` | UA choice | accept |
| Visibility | shown on scroll, held 500 ms, faded in 200 ms; hover and drag hold it; none at rest, also for `scroll` | "should be displayed" for `scroll`: the UA picks its mechanism (overlay UIs hide at rest) | accept (Blitz's choice) |
| Hit and drag | thumb drag, hover state; a faded thumb takes no input; no track click, no arrows | UA choice | accept |
| `scrollbar-width` | `auto`, `thin`, `none` | CSS Scrollbars 1; on the root it applies to the viewport | boxes: as is; viewport: 0051 |
| `scrollbar-color` | thumb and track colors | CSS Scrollbars 1; on the root it applies to the viewport | boxes: as is; viewport: 0051 |
| `scrollbar-gutter` | not parsed (Gecko only in Stylo) | CSS Overflow 3: "Overlay scrollbars do not consume space" | no effect for overlay thumbs: nothing to do |
| Accessibility | no scrollbar nodes in the AccessKit tree | no requirement (the ARIA `scrollbar` role is for author widgets) | accept |
| Frames | `is_animating` while a fade runs (700 ms); `resolve` drops finished entries | Q16: no frames while idle | measured below |

**0051** (patches README): `thumb_rect` and `drag_ratio` shared by boxes and the viewport;
`BaseDocument::viewport_wants_scrollbar`, `viewport_scrollbar_thumb`; a `ScrollbarRef` of the
root element names the viewport's thumbs (the root's used `overflow` is `visible`); a
viewport scroll shows them; `hit_with_scrollbar` tests them over the tree; a drag reads the
pointer in client coordinates; `paint_scene` draws them after the root. Code +369 −189
(about 180 lines moved), test +165.

| Check | Result |
|---|---|
| Remove the fix: 0051's code reversed (dev checkout, tests kept) | blitz-tests `viewport_scrollbars`: 6 of 8 fail (thumb painted, root `scrollbar-color`, root `scrollbar-width`, drag, client-coordinate drag, fade); 2 guards pass (at rest, `overflow: hidden`) |
| Only `scrollbar_pointer_pos` back to page coordinates | `viewport_thumb_drag_follows_the_pointer_in_client_coordinates` fails (scrolled to 900, not 582) |
| Host test `perf::tests::scrollbars_show_on_scroll_and_fade` without the host feature | fails (`List`: no thumb, no frames asked) |
| The same test without 0051's code in `blitz-src` | fails (`Doc`: no viewport thumb) |
| Goldens | none changed: thumbs are not painted at rest, and the harness waits for the fade after a scroll step (`finish_blitz_animations`), so its screenshots never show one |
| Q16 idle | the CI window checks: 0 host frames (below) |
| Fade end | after the fade `is_animating` is false (blitz-tests `viewport_thumb_fade_ends`, the host test): the window loop stops asking for frames |
| Frame bench (`perf::tests::frame_bench`, 15 steps, release) | `Scroll` frames record 2 more paint commands (the thumb's fill and stroke), for example List 10,000 72 to 74, Doc 10,000 67 to 69; other cases the same count. Paint medians before and after within noise: List 10,000 Scroll 0.744 and 0.618 ms, Doc 10,000 Scroll 0.769 and 0.690 ms, Table 10,000 Scroll 2.467 and 2.209 ms; Idle frames List 10,000 0.802 and 0.634 ms |

- **Upstream checks** (patches README): blitz-tests 507 passed and the same 2 failed
  (`inline_svg_restyle`); `fragment_link_uses_auto_scroll_behavior_from_root_style` now
  checks the instant scroll by its offset, as `is_animating` also covers the thumb's fade;
  blitz-dom 131 passed and the same 1 failed (`hover_styles_apply_and_clear`), also with
  `scrollbars`; blitz-paint 12 passed; `cargo check` with no code warnings.
- **Harness cost.** After a scroll step the harness waits about 700 ms of real time for the
  fade (`finish_blitz_animations`, as for a smooth scroll); `m5/biglist` has 13 such steps.
- **CI** (`CI_TIMEOUT=1500`, one step at a time in the shared lock, in the work tree; step
  times from ci.sh): blitz-test 425 s (no golden changed), blitz-window 41 s (todos idle
  3 s: 0 ms CPU, 0 host frames), blitz-windows 7 s, blitz-dev-window 80 s, blitz-a11y
  17 s (AT-SPI: counter 5 nodes, todos 10, widgets 70, windows 19), blitz-cross 108 s (4
  built), blitz-release-smoke 335 s: all pass.
- **Deviations.** (1) No golden changed (see the table): no golden to review. (2) The
  harness cannot show a thumb (it waits for the fade), so the host side is a unit test,
  not a pixel golden. (3) One upstream test line changed in 0051 (`fragment_navigation.rs`).

### A4: leaving blocks and the css transition (2026-11-25)

Step A4 of `docs/ANIMATION_DESIGN.md`, the desktop half (8.3.4; the contract is 8.3.3).

| Part | Where | What |
|---|---|---|
| Adapter | `platforms/blitz/engine/engine.zig`, `ops.zig` | `intro`, `leave`, `onLeave` hooks; ops `INTRO(12)`, `LEAVE(13)` with the base handle of the block's clone; export `boink_engine_left` |
| Phases | `host/src/blitzview.rs` | the playing elements (refs of the clone at `base`, global specs), Headless UI v2 phase attributes, two style passes after the batch (`phases`), the leaving range `inert` and marked for the router (`LEAVING`) |
| End check | `blitzview.rs` `finished_leaves`, `ui::run_leaves` | no pending, running or paused animation under the range, infinite ones aside (Blitz 0052 `end_time`), or the 10 s guard on the animation clock; then `engine::left` and its REMOVE |
| Window | `host/src/window.rs` | `run_leaves` after the queued animation events of each turn; the loop wakes at the guard (`ui::next_leave_guard`) |
| Render law | `opdom.rs`, `blitzview.rs` `canon_of` | leaving nodes and the four phase attributes are not part of it |

**Blitz patch 0052** (patches README): `AnimationInfo::end_time`, the end time of each entry
of `get_animations` (Web Animations 1, `getComputedTiming().endTime`). A missing feature of
our own 0037 query: without it a spinner under a leaving dialog holds the leave for 10 s.
Blitz already hit-tests an inert node as with `pointer-events: none` and moves the focus out
of an inert subtree (0050), so inert needs no patch.

| Revert check (the change reversed in the work tree) | What fails |
|---|---|
| The router's drop of a leaving chain | `queue/leave`: `#ends` 2, expected 1 (the leave's `transitionend` reached `#outer`) |
| Infinite animations count (no `end_time` check) | `queue/leave`: `#pa` and `#spin` stay, `expect animating false` fails |
| No guard | `queue/leave`: `#pb` stays after 10.1 s |
| Blitz canon sees leaving nodes | `dialog_open`, `queue/leave`: the render law |
| Blitz canon sees the phase attributes | `dialog_open`, `queue/leave`: the render law |
| Text DOM canon sees leaving nodes | `dialog_open`, `queue/leave`: the render law |
| No second step (`phases`) | all three scripts: the opacity stays 0 |
| A leave ends at once | `dialog_open`, `queue/leave`: `#dlg` gone at once |
| No own clone (`clones`) | `dialog_open`, `queue/leave`: no phase attributes, opacity 1 at once |
| No global spec | `queue/leave`: `#gin` plays nothing |
| `expect animating` without the waiting leaves | `queue/leave`: false during the guard wait of `#pb` |
| The intro keeps `data-enter data-transition` | `dialog_open`, `queue/leave` |
| No M0 leave (`view::flush` without Blitz) | `m0/leave`: `#pa` stays |
| 0052: `end_time` 0 (dev checkout) | blitz-tests `get_animations_gives_the_end_time` |

- **Window.** A probe (a timer opens a fading part and closes it, not committed): the
  animations ended 523 ms after the first frame, 1 frame by the host after their end (the
  REMOVE), then no frame: idle stays at 0 host frames.
- **CI** (`CI_TIMEOUT=1500`, one step at a time in the shared lock, in a clean work tree):
  blitz-test 645 s (`ui` 67 of 67 with `parity/dialog/dialog_open`, `dialog_motion` and
  `queue/leave`; sched 14 of 14; M0 `leave`), blitz-window 43 s (todos idle 3 s: 0 host
  frames; anim window: 1 frame after the end), blitz-windows 7 s, blitz-dev-window 48 s,
  blitz-a11y 19 s, parity-web 11 s (`dialog_open` and `dialog_motion` with the shared
  attribute steps), `zig build boink-test` (68 PASS): all pass.
- **Not tested:** `onLeave` (the tasks of a frozen block are canceled at its leave, not at
  its `left`) has no script; the window's guard wake has no window check.

**Leave end time** (follow-up from A10, 2026-11-25). A leave whose start time plus duration is
not exact in f64 ended one step late: a 100 ms fade that started at 200 ms ends in Stylo at
0.2 + 0.1 = 0.30000000000000004 s, so at the clock's 0.3 s Blitz still gave it as running.
The FLIP has the same finding (D5, finding 3).

| Before | After |
|---|---|
| `finished_leaves` asks `runs`: Stylo's play state | `runs_at` (`blitzview.rs`): a pending or running animation under the range ends on the host's clock in ms, at the leave's `since` plus its `end_time` (the leave's transitions start in its `phases` pass, at `since`); a paused one runs until Stylo finishes it; `GUARD_S` as before |
| `tests/parity/ui/ui_dialog.txt`, `ui_popups.txt`: the leave check 10 ms after the end | the check 1 ms before the end (still there) and at the exact end (gone), on both hosts |

- No Blitz or Stylo patch: patch 0009 reads CSS times exactly, and the f64 sum is a property
  of the clock, not a spec bug.
- An animation under the range that starts after `since` (not a case of the leave's own
  phases) can end early by this check. One that started before `since` is not affected
  (Stylo ends it first).
- Revert check: `finished_leaves` back to `runs`: `parity/ui/ui_popups` and
  `parity/ui/ui_dialog` fail (the list and the dialog stay at the exact end time,
  `expect animating` is true).
- `tests/parity/dialog/*.txt` had no 10 ms slack (their leave checks are 50 ms after the
  end), so they did not change.

### A5: revival (2026-11-25)

Step A5 of `docs/ANIMATION_DESIGN.md`, the desktop half (the contract is 8.4.3; the shared
part is 8.4). No Blitz patch: Stylo already reverses an interrupted transition from its
current value (CSS Transitions 1, the shortened reversed duration), so the web's values hold.

| Part | Where | What |
|---|---|---|
| Adapter | `platforms/blitz/engine/engine.zig`, `ops.zig` | hook `revive`, op `REVIVE(14) a=first b=last c=base`; revival is on. A late `boink_engine_left` gives 0 (the engine's `left` is false for a live block) |
| Op reader | `host/src/engine.rs` | `Op::Revive` |
| Applier | `host/src/blitzview.rs` `apply_run` | the leave of the block is found by its clone's base handle (`Leave::base`) and dropped, so `finished_leaves` never calls `left` for it; its own top nodes lose the router's `LEAVING` mark of that block, and `inert` when no other leave marks them; its playing elements (`Leave::els`, recorded at LEAVE) lose `data-leave`, get `data-enter data-transition`, leave this batch's `fresh_out` and go to `fresh_in`, so `phases` takes `data-closed` away after its first style pass. They are then entering elements |
| Text DOM | `host/src/opdom.rs` | the range is the view's again. This DOM gets every op, also when a Blitz document plays them, so this arm runs in every revival (see the follow-up below) |
| Window | `host/src/ui.rs`, `window.rs` | `run_leaves` gives the number of freed blocks; with `--boink-exit-after` the window prints when an outro ended |

| Test | What |
|---|---|
| `parity/dialog/dialog_revive` | the web's script, its attribute steps now shared: one element of each, 0.5, 0.75 after 50 ms, 1 after 150 ms, no phase attribute, the render law, then its own close button with a full outro |
| `queue/revive` | A4 leftover: the task a handler of the part started stops when the part starts to leave (`onLeave`) and does not start again at the revival; the part's task node (a subscription) starts again |
| `guard_window_check` (`scripts/blitz.sh window`) | A4 leftover: a task hides a part whose outro is a paused animation; with no other input the loop wakes at the 10 s guard: the outro ended 10,300 ms after the first frame, 1 host frame in 14 s |

| Revert check (the change reversed in the work tree) | What fails |
|---|---|
| REVIVE ignored by the applier | `dialog_revive`: `data-leave`, `data-closed` stay; the render law (`inert`); `queue/revive` |
| The leave not dropped | `dialog_revive`, `queue/revive`: the render law (the nodes stay leaving) |
| The `LEAVING` mark kept | `dialog_revive`, `queue/revive` |
| `inert` kept | `dialog_revive`, `queue/revive`: the render law |
| `data-leave` kept | `dialog_revive`, `queue/revive`: `data-leave` of `#dlg` |
| No enter phase (not in `fresh_in`) | `dialog_revive`: `data-closed` stays, opacity 0.25 in place of 0.75 |
| No `revive` hook in the adapter | `dialog_revive`: 2 of `#dlg`, `#tw`, `#box` (a new block mounts) |
| `onLeave` does nothing | `queue/revive`: 2 tasks run after the leave, `done 1` |
| No guard wake in the window | `guard_window_check`: the outro ended at 14,000 ms (the exit) |

- **Not tested** at first (the follow-up below tests all three): a REVIVE in the same batch
  as its LEAVE, the text DOM's REVIVE arm, and a leaving block under a revived one that
  shares its top nodes.
- **CI** (`CI_TIMEOUT=1500`, one step at a time in the shared lock, in a clean work tree):
  blitz-test 428 s (`ui` 69 of 69 with `dialog_revive` and `queue/revive`; sched 14 of
  14), blitz-window 60 s (todos idle 3 s: 0 host frames; anim window: 1 frame after the
  end; guard window: woke at 10,300 ms), blitz-windows 7 s, blitz-dev-window 43 s,
  blitz-a11y 17 s, parity-web 12 s (`dialog_revive` with the shared attribute steps),
  `zig build boink-test` (68 PASS): all pass. Before the change, A4's adapter with the A5
  engine (b4ab9e3): the full blitz-test passes (`ui` 67 of 67, sched 14 of 14).

#### A5 follow-up: nested leaves, the text DOM, one batch (2026-11-25)

Test `queue/nest`, now `parity/nest/nest_tops` (`tests/parity/nest/nest_desktop.roc`,
`nest_tops.txt`, the same script on the web host). Where top nodes are shared:
the engine gives each part of a template or an L3 view one block, and a part's range starts
at the first live block of its lead slot (`firstNode`). So a leaving block is in the range of
another block only when it lies after a live block of the same slot: item `y` of an `each`
leaves after item `x`, in a `show` part that holds only the `each`. The part then leaves
because `x` has a `global` spec.

| Case of `queue/nest` | Before the fix | After |
|---|---|---|
| 1. `y` leaves, the part leaves, the part comes back | `y` lost `data-leave` and got `data-enter` (its fade reversed: opacity 0.625, not 0.375); the render law failed (the text DOM showed `y`) | `y` stays in its leave (inert, `data-leave`) and ends with its own `left`; the part enters; the law holds |
| 2. `y` leaves (400 ms), then the part (200 ms) | as after | the part waits for `y` too (its nodes are in the range, 5.2): one step, `left` for `y`, then for the part, nothing after |
| 3. the same, `y` ends first | as after | one `left` for each, at its own end |
| 4. the part comes back after `y` went | as after | the part enters, the law holds |
| 5. a task writes `a = false` and `a = true` in one turn | as after | the part stays: not leaving, not inert, no phase attribute at the end |

| Fix | Where |
|---|---|
| A LEAVE does not play the elements of a block that already leaves in its range (`in_leave`: the element or a node above it has a `LEAVING` mark). So a REVIVE does not send them to the enter phase | `host/src/blitzview.rs` `apply_run`, `Op::Leave` |
| The text DOM keeps the base handles of the leaves that mark each top node; a REVIVE takes away its own mark only (before: a REVIVE made all nodes of its range the view's again) | `host/src/opdom.rs` |

The Blitz applier already kept the inner leave's mark and `inert` (per-block `LEAVING`
marks), and `left` came once per block in all orders.

- **The text DOM's REVIVE arm** is not dead code. `view::flush` gives every op to the text
  DOM, also when a Blitz document plays them. The render law reads it, so the arm runs in
  every revival: with the arm off, `dialog_revive`, `queue/revive` and `queue/nest` fail
  the law. The M0 driver needs no test: with no Blitz document every leave ends at once.
- **A REVIVE in the same batch as its LEAVE** can come. `hostlib/engine/engine.zig` has no
  guard for it: `takeGone` takes any block of the slot's `gone` list, also one that went
  there in an earlier refresh of the same batch. The desktop host applies the queued task
  writes of one turn with no flush between them (`tasks::apply_queued`), so two writes give
  `LEAVE REVIVE` in one batch (case 5; a probe of `view::flush` showed the batch). The
  applier handles it: the LEAVE sets `data-leave data-transition` and `inert`; the REVIVE
  undoes them and moves the elements from `fresh_out` to `fresh_in`, so `phases` sets no
  `data-closed` and nothing plays.
- **The web host** (not changed; `platforms/web/` is not ours): `runtime.js` has the two
  faults of case 1. A node has one `__boinkLeaving`, so the part's LEAVE takes over the
  nodes of `y` and its REVIVE makes them not inert and not leaving (the render law sees
  `y`); and `playing` gives the part's LEAVE the elements of `y`, so the REVIVE reverses
  them. So `queue/nest` had no web copy. Later (424133b) `runtime.js` got the same fix, and
  the test moved to `tests/parity/nest/`: one script, `nest_tops.txt`, for the two hosts
  (window `200 300`, the web parity size; the values did not change, because the opacity
  values come from the clock only).

| Revert check (`.tmp/a5e/mutants.sh`, in the work tree) | What fails |
|---|---|
| No `in_leave` filter at LEAVE | `queue/nest`: `data-leave` of `#y` missing, `data-enter` set, opacity 0.625 |
| The text DOM's REVIVE takes away all marks | `queue/nest`: the render law (3 steps) |
| The text DOM's REVIVE does nothing | `queue/nest`, `queue/revive`, `dialog_revive`: the render law |

- **CI** (`CI_TIMEOUT=1500`, one step at a time in the shared lock, in a clean work tree):
  blitz-test 544 s (`ui` 70 of 70 with `queue/nest`; sched 14 of 14), blitz-window 57 s,
  parity-web 12 s: all pass.

### D4: built-in kinds (2026-11-25)

Step D4 (= A7) of `docs/ANIMATION_DESIGN.md`, the desktop half (the contract is 8.5.5; the
shared part is 8.5, 716019b), with D4b's desktop additions (8.5.7.3: decoded values, `linear()`
easings, the kind `custom`). No engine, op or ABI change.

| Part | Where | What |
|---|---|---|
| Spec parser | `host/src/motion.rs` | `Spec::parse`: `kind (name=value)* [always] [global]`; `fade`, `fly`, `slide`, `scale`, `blur` are built-ins, `custom` too; any other kind is `None` (the `css` phases of A4). Every value is decoded (`value`: `%XX`, either case; the raw text if the bytes are not UTF-8, as `decodeURIComponent` on the web). A missing or bad number gets Svelte's default, so a spec never makes bad CSS |
| `custom` | `motion.rs` `frames`, `Spec::rules` | the decoded `frames` body (`P%{style}...`) is the intro rule; the outro rule has each `P%` at `(100 - P)%` with the same style, so the easing runs forward in time (no `animation-direction: reverse`). A body not in this form (a brace in a style) gives an empty rule, so it cannot end the host's rule |
| `linear()` easing | the inline `animation` | Stylo takes `linear(0, 0.25 50%, 1)`: `#lin` has 0.25 at 100 ms and 0.625 at 150 ms, as on the web. No gap |
| Registration | `blitzview.rs` `Anim::spec`, `apply_all`, `BlitzView::set_keyframes` | at the TEMPLATE op (`motion::specs_in`, the ` data-boink-t\|in\|out="..."` values) or at the first play: once per spec text. Its two rules, `boink-kN-in` (`from` = the closed state) and `boink-kN-out` (`to` = the closed state), go into one host `<style>` in each window document's `<head>` (made at the first rule; new windows get it), not under `<body>`, so the render law does not see it. `Blitz::keyframes` counts the specs |
| Play | `blitzview.rs` `apply_run` (INTRO, LEAVE, REVIVE), `phases` | a built-in element leaves the `css` lists and loses the four phase attributes; a `css` element stops its built-in. `phases`: the old built-in stops (its progress read on the host clock), a style pass, then the inline `animation: <rule> <duration>ms <easing> <delay>ms 1 both` (`set_style_property`, so no attribute changes), a second pass starts it |
| `slide` | `phases` | the open values (`resolved_style_value` of `height` or `width`, paddings, margins, borders, after the first pass) as `--boink-size`, `--boink-p1` ... `--boink-b2`; the rule has `var()` at the open end. Stylo takes `var()` in keyframes |
| Restart | `Motion::progress` | a built-in of the other side runs: `delay = -(1 - p) * duration` |
| Reduced motion | `phases` | the document's viewport (`motion reduce`, the portal): no inline animation unless the spec has `always`. An intro shows at once; an outro has no animation, so its leave ends in the same turn |
| End | `finished_leaves` | an intro whose end passed on the host clock loses its inline animation (no fill stays). An outro is part of its leave's end check (A4) |
| Harness | `uiscript.rs` | `expect keyframes N` |

**Stylo patch 0009** (`../../platforms/blitz/patches/stylo/README.md`): Servo read a
computed `<time>` (f32 seconds) with `as f64`, so `200ms` was 0.2000000029 s and a transition
or animation still ran at its end time. The web ends it there, and the shared scripts check
at exact end times (`builtin_reduce`: `expect animating false` and the leave of `#box` at
200 ms, held by the 200 ms transition of `#css`; `builtin_motion`: the leave of `#def` at
400 ms). Patch rule: a bug against the spec (the after phase starts at the end time). The
times are now read through the f32's shortest decimal form. The existing animation scripts
give the same output with it.

| Revert check (`.tmp/d4d/mutants.py`, `mut8.py`, in the work tree, each run time limited) | What fails |
|---|---|
| Every kind plays as `css` (no dispatch) | all four `builtin_*`: `#fade` opacity 1, not 0 and 0.5 |
| Reduced motion ignored | `builtin_reduce`: `#fade` opacity 0, not 1; 1 animation on `#fade` |
| `always` ignored | `builtin_reduce`: `#always` opacity 1, not 0 and 0.5 |
| No cache of a spec (counted at each play) | `builtin_once`: 19 and 52 specs registered, not 9 |
| A restart at 0, not at the current progress | `builtin_revive`: `#fade` 0, not 0.5; `#fly` `matrix(1, 0, 0, 1, 0, 20)` |
| `fly` keyframes with `x` and `y` swapped | `builtin_motion`, `builtin_revive`: `#fly` `matrix(1, 0, 0, 1, 10, 0)` |
| `slide` open size not measured | `builtin_motion`, `builtin_revive`: `#slide` height 0px, not 10px |
| The intro keeps its inline animation after its end | `builtin_motion`: `#slide` overflow hidden, not visible |
| No registration at TEMPLATE (only at play) | unit test `builtin_specs_register_at_template` |
| A built-in keeps the `css` phase attributes | unit test `builtin_takes_over_from_css_and_back` |
| A `css` phase keeps the built-in (no stop at REVIVE) | unit test `builtin_takes_over_from_css_and_back` |
| D4b: no decoding of values | `builtin_custom`, `builtin_custom_revive`: `#cust` opacity 1, not 0; transform none |
| D4b: `custom` not a built-in (plays as `css`) | `builtin_custom`, `builtin_custom_revive`: the same |
| D4b: the `custom` outro plays the frames in the intro's order | `builtin_custom`, `builtin_custom_revive`: `#cust` 0.25, not 0.75; `matrix(1, 0, 0, 1, 30, 0)` |
| D4b: reduced motion ignored for `custom` | `builtin_always`: `#cust` opacity 0, not 1 |
| Stylo 0009 not applied (measured before the patch) | `builtin_reduce`: `animating: true` two times, `count of #box: 1`; `builtin_motion` and `builtin_revive`: the leave of `#def` at 400 ms (before a host-side end check that the patch made needless) |

- **Window.** A probe (a task shows a part with `fade` at 300 ms and hides it with `fly` at
  1000 ms; not committed): the animations ended 1311 ms after the first frame, 1 frame by
  the host after their end (the REMOVE), then no frame: idle stays at 0 host frames.
- **CI** (`CI_TIMEOUT=1500`, one step at a time in the shared lock, in a clean work tree at
  18fd263 with this change): blitz-test 647 s (`ui` 77 of 77 with the seven
  `parity/builtin/builtin_*`; sched 14 of 14; the host's unit tests), blitz-window 57 s
  (anim window: 1 frame after the end; guard window: woke at 10,300 ms), blitz-windows 5 s,
  blitz-dev-window 48 s, blitz-a11y 17 s, parity-web 20 s (the seven `builtin_*` on the
  web too), `zig build boink-test` 50 s: all pass.
- **Tests:** the seven `parity/builtin/builtin_*` scripts (D4's motion, revive, reduce, once: 55, 43, 31, 20 steps; D4b's custom, custom_revive, always: 48, 34, 24 steps), and the `motion` and `builtin_*` unit tests (10).
- **Not tested:** a spec from an attribute hole (registered at its first play; the engine
  sends built-in specs as static attributes in these apps); a `css` intro after a built-in
  outro on one element; two windows (a new window gets the rules at creation, no script).

### D5: FLIP (2026-11-25)

Step D5 (= A8) of `docs/ANIMATION_DESIGN.md`, the desktop half (the contract is 8.6.5; the
shared part is 8.6, 9a10246). One new op, no ABI change.

| Part | Where | What |
|---|---|---|
| Adapter | `engine/engine.zig` `Native.flip`, `engine/ops.zig` | `FLIP(15) a=anchor`, the other words 0. The hook turns FLIP on in the shared engine. Not a DOM op (`domOps`) |
| Op reader | `host/src/engine.rs` | `Op::Flip { anchor }`, text form `FLIP #anchor`; the text DOM (`opdom.rs`) ignores it |
| Record | `blitzview.rs` `apply_all`, `apply_run` | a batch with a FLIP op first resolves the anchor's document at the animation clock, before any op of the batch. At the op: each element before the anchor (back to the first child) with `data-boink-animate`, not yet kept in this batch, keeps its client rect (`get_client_bounding_rect`) |
| Fix | `flip_play` | a kept element under a leave mark, not fixed yet: its running FLIP stops; unless its `position` is `absolute` or `fixed`, it gets inline `position: absolute`, its resolved `width` and `height`, `left: 0px` and `top: 0px`; after a style pass, `left` and `top` move its border box to its kept rect. Its `style` attribute is kept |
| Play | `flip_play` | each other kept element in the document: its running FLIP stops; a style pass; all new rects; each one with `dx`, `dy` not both 0 (and not reduced motion without `always`) gets inline `transition: none` and `transform: translate(dxpx, dypx)`, a style pass, then `transition: transform <duration>ms <easing> <delay>ms` and no inline `transform`, a style pass, which starts the transition |
| Stop | `stop_flip` | inline `transition: none` and `transform: translate(0px, 0px)` (this cancels the transition), removed after the next style pass when the element does not play again |
| End | `finished_leaves` | a FLIP whose end passed on the host clock (ms): inline `transition: none`, no inline `transform`, a style pass (the transition is cancelled at its end value), then no inline `transition` |
| REVIVE | `apply_run` | a fixed top node of the revived range that no other leave marks loses the five inline values of the fix; when its `style` attribute set one of them, the attribute is applied again. A write of the `style` attribute (ATTR) forgets the fix |
| Frames | `Blitz::is_animating` | true while a FLIP is in the list, so the loop draws until `finished_leaves` ends it |
| Spec | `host/src/motion.rs` `FlipSpec` | any kind plays as `flip`; `duration` (400), `delay` (0), `easing` (cubic out), `always`; every value decoded |

Findings (no Blitz or Stylo patch):

- **The client rect has the transform.** Blitz's `get_client_bounding_rect` maps the border
  box through the element's transform and those of its containing blocks (our patch 0021),
  from the transform of the last style pass. So the record needs no added translation (8.6.5
  said Blitz's rect does not include it): the pass before the batch gives the place with the
  running FLIP's translate (`flip_reorder`: the reverse at 100 ms starts `#a` at 30).
- **No transition stops when its `transition` goes.** Without the inline `transition`, the
  element has `transition: all 0s`, and a running transition whose end value (the element's
  own transform) does not change runs on (CSS Transitions 1, 3: it is cancelled only when no
  `transition-property` matches or the end value changes). Stylo does what the spec says. The
  host stops a FLIP with `transition: none` (no matching property) and an identity translate.
  Revert check: `flip_reorder` and `flip_leave` fail (the second reverse starts at 60, not 30).
- **A transition ends a rounding step after its end time.** A FLIP that started at 100 ms
  with 200 ms ends in Stylo at 0.1 + 0.2 = 0.30000000000000004 s, after the clock's 0.3 s, so
  at 300 ms it was still running at `matrix(1, 0, 0, 1, 0, 0)` and `expect animating` was true.
  The host ends a FLIP on its own clock in ms (as `Motion::ended`) and cancels the transition
  there. No Stylo patch: patch 0009 reads the times as the style gave them; the f64 sum of two
  exact times is a property of the clock, not a spec bug, and the host can end its own FLIPs.

Deviations from the web (8.6.5 allows the first):

- An element with a transform of its own: the transition runs from the translate to its own
  transform (the web adds the translate to it, `composite: add`), so its own transform is not
  there at the start.
- The FLIP is a CSS transition, so Blitz fires `transitionrun`, `transitionstart` and, at the
  host's end, `transitioncancel` at the element (the web's Web Animation fires none of them).
- The places come from a style pass before the batch's first op. When an op of the same batch
  before the FLIP op changes the layout (not seen in the engine's op order for one each), the
  web reads the place after that op.

| Revert check (`.tmp/d5d/mutants.py`, in the work tree; each run: host build, the five scripts, `cargo test -- flip`, time limits 900, 600 and 600 s) | What fails |
|---|---|
| Adapter: no `flip` hook (the engine sends no FLIP) | all five scripts: `#a` transform none, not `matrix(1, 0, 0, 1, 0, -60)` |
| No record at the FLIP op | all five scripts, the same |
| The walk goes after the anchor, not before it | all five scripts, the same |
| No style pass before the batch | unit test `flip_reads_places_after_the_batch_before` (the scripts pass: the harness resolved before each step) |
| No fix of a leaving element | `flip_leave`, `flip_revive`, `flip_remove`: `#b` rect `0 80 100 20`, not `0 100 100 20` |
| Fix without `left`/`top` | the same |
| No unfix at REVIVE | `flip_revive`: `#b` position absolute, not static; transform none, not 20 |
| A running FLIP not stopped | `flip_reorder`, `flip_leave`, `flip_revive`: `#a` 60, not 30, after the second reverse |
| A FLIP stopped by removing its inline values (no cancel) | the same |
| The rects in the wrong order (`last - first`) | all: `#a` 60, not -60 |
| No inverse (a translate from 0) | all: `#a` `matrix(1, 0, 0, 1, 0, 0)`; the unit test |
| Reduced motion ignored | `flip_reduce`: `#a` -60, not none |
| `always` not read | `flip_reduce`: `#a2` none, not -60; unit test `flip_spec` |
| Delay and duration swapped in the transition | all five: `#a` -60 at 100 ms, not -30; unit test `flip_spec` |
| No cancel at the end (only the inline values removed) | `flip_reorder`, `flip_leave`, `flip_revive`: `matrix(1, 0, 0, 1, 0, 0)` at the end, not none; `animating: true` |
| A FLIP never ends | all five: `matrix(1, 0, 0, 1, 0, 0)` at the end, not none |

16 revert checks, all killed. Not killed by a script (no case in the shared app): the ATTR
write that forgets a fix (a leaving block gets no writes), `is_animating` with the FLIP list
(the Stylo transition keeps the window drawing until the host's end in these cases).

- **Window.** A probe (`flip_desktop.roc` with a task: a reverse at 300 ms, `b` dropped at
  700 ms and back at 800 ms; not committed; `--boink-exit-after 3000`): 92 frames, the
  animations ended 1015 ms after the first frame, 0 frames after their end (0 by the host),
  idle after.
- **Tests:** `parity/flip/flip_reorder`, `flip_leave`, `flip_revive`, `flip_reduce`,
  `flip_remove` (42, 35, 34, 22, 16 steps; 33, 28, 25, 13, 11 checks, the web's values) in
  `scripts/blitz.sh ui` with `tests/parity/flip/flip_desktop.roc`; unit tests `flip_spec`
  (`motion.rs`) and `flip_reads_places_after_the_batch_before` (`blitzview.rs`).
- **CI** (`CI_TIMEOUT=1500`, one step at a time in the shared lock, in a clean work tree at
  9a10246 with this change): blitz-test 682 s (`ui` 82 of 82 with the five
  `parity/flip/flip_*`; the host's unit tests 63 passed), blitz-window 55 s (anim window: 1
  frame after the end; guard window: woke at 10,301 ms), blitz-windows 6 s,
  blitz-dev-window 47 s, blitz-a11y 17 s, parity-web 24 s, `zig build boink-test` (87
  PASS): all pass.
- **Not tested:** a FLIP in a secondary window (the code is per document); an element with
  a transform of its own; a `delay` (the scripts use 0).

### A9: frame subscriptions (2026-11-25)

Step A9 of `docs/ANIMATION_DESIGN.md`, the desktop half (the contract is 8.7.5; the shared
part is 8.7, cf2805b). Host only: no engine, adapter, ABI or Blitz change. The sub kind
`frame` arrives as `SUB b i "frame" ""`, as `every` and `media` do.

| Part | Where | What |
|---|---|---|
| Table | `host/src/view.rs` `frame_op`, `due_frames` | the `frame` subscriptions in SUB order, each with its SUB number and the frame at its mount. A SUB again is a new entry at the end; an UNSUB removes it at once |
| Frame count | `view.rs` `frame_no`, `ui.rs` `frame_drawn` | a window's drawn frame or the harness's `advance` adds 1 |
| Fire | `ui.rs` `run_frames` | once per frame (`frame_fired`): the entries mounted before this frame, in SUB order, from a list made before the first fire. Before each fire the entry must still be there (same SUB number): an UNSUB from an earlier fire of the same frame stops it. One that a fire mounts has the frame of its mount, so it waits for the next frame |
| Window | `window.rs` `turn`, `redraw` | the turn fires the subscriptions with the host clock (`anim::now()` in ms, as text) after the timers, so the next frame's resolve shows the update. A window with a mounted subscription asks for its next frame in the turn and in `redraw` (it counts as animating, so the idle report gives the end of the subscriptions as "the animations ended"). With none mounted, nothing changes: the loop waits |
| Harness | `uiscript.rs` | `advance MS`: the clock moves, then one frame (fires with the virtual time, an integer as text), then the resolve and the settle. `until`: while a subscription is mounted, the clock moves in frames of 16 ms, as the web runner's `until`, so the lines are the same on each run. `expect animating` is also true while one is mounted. New steps `expect calls N` (`Stats::last_calls`, the engine's `STAT_CALLS` of the last update, as the web's `app.stats.calls`) and `expect frames N` (fires since the start) |

Decisions:

- **Fire in the turn, not in `redraw`.** `redraw` runs no Roc (5.2). The turn after a frame
  fires, then the window asks for the next frame, which resolves at a time a little after the
  fire. On the web the handler also runs before the frame's style and layout.
- **The mount frame.** A subscription mounted by an event in a turn after a frame was drawn
  fires first at the next frame, as a rAF callback asked for in an event. The list made before
  the first fire alone does not give this: it is also the reason for the mount frame.

| Revert check (`.tmp/a9d/mutants.py`, in the work tree; each test run capped, time limit 900 s) | What fails |
|---|---|
| `advance` fires no frame | `frame_tween`: `#bar` "0", not "250"; 6 hole calls, not 3 |
| No mount-frame filter (a frame fires subscriptions mounted at that frame) | unit test `frame_order_and_mount_frame` |
| The mount frame is not kept (`at` = 0) | the unit test |
| An UNSUB does not remove the entry | `frame_tween`: `animating: true`, 8 fires, not 7 |
| No check before each fire (a subscription unmounted by an earlier fire of the same frame fires) | `queue/frames` |
| Reverse SUB order | the unit test and `queue/frames` |
| The payload is "0", not the virtual time | `frame_tween` |
| `expect animating` ignores frame subscriptions | `frame_tween`: `animating: false` after `#go` |
| `expect calls` reads the running total (`Stats::calls`) | `frame_tween` |
| `until` fires no frame (wall time only) | `frame_spring`: `subs 0` never holds in 2000 ms |
| Window: the turn fires no frame subscription | window check: the tween never ends ("animating still", frames for all 3 s) |
| Window: `redraw` does not count a frame subscription as animating | window check: no end is reported (the turn's ask still draws the frames; 168 frames, then idle) |
| Window: the turn asks for frames after the UNSUB too | window check: 329 frames by the host after the end |

13 revert checks, all killed. Not killed by a test: the once-per-frame guard (`frame_fired`).
The harness fires once per `advance` anyway, and in a window a second fire in one frame (a
turn after input) changes no frame count. The list made before the first fire is not killed
alone: the mount frame also keeps a subscription mounted by a fire for the next frame.

- **Window.** `scripts/blitz.sh window` (CI step blitz-window), new `frame_window_check`
  with `tests/blitz/queue/frame.roc` (a 1 s tween from its first frame; nothing is
  injected): 143 frames while the tween ran, its frame subscription ended 1011 ms after the first frame, 0 frames by the host after its end (the anim window check in the same run: 144 frames, 1 after the end).
- **Tests:** `parity/frame/frame_tween`, `frame_stop`, `frame_spring` (the web's scripts and
  values, `tests/parity/frame/frame_desktop.roc`) and `queue/frames` (`tests/blitz/queue/frames.roc`:
  two subscriptions in SUB order, an UNSUB by an earlier fire of the same frame, a mount by a
  fire, an UNSUB in its own fire) in `scripts/blitz.sh ui`; unit test
  `frame_order_and_mount_frame` (`view.rs`).
- **CI** (`CI_TIMEOUT=1500`, one step at a time in the shared lock, in a clean work tree at
  cf2805b with this change): parity-web 33 s, blitz-test 463 s (`ui` 86 of 86 with the three `parity/frame/frame_*` and `queue/frames`; the host's unit tests 64 passed), blitz-window 65 s, blitz-windows 6 s, blitz-dev-window 57 s, blitz-a11y 20 s, `zig build boink-test` (90 PASS): all pass. A first blitz-a11y run failed 3 checks of the widgets combo box focus (`grab_focus`, active descendant) and passed on the next run with no change (that app has no frame subscription).
- **Not tested:** a frame subscription in a secondary window (the window of the block asks for
  the frames); two windows that draw at different rates (each drawn frame counts; the fires
  are once per frame of any window).

### E2: generic kinds (2026-11-26)

Step E2 of `docs/ANIMATION_ENGINES.md`, the desktop half (the contract is 12.3; the web half
is E1, c4792ca). Host only, with one Stylo patch: no engine, op, ABI or Blitz change. The old
kinds (`fade` ... `custom`, `flip`) keep their code (E4 removes it).

| Part | Where | What |
|---|---|---|
| Spec | `host/src/motion.rs` `Kind::Keyframes`, `Spec::parse` | `keyframes duration=D delay=D easing=E frames=F [always] [global]`, the grammar of `custom`; default easing `linear` |
| Rules | `Spec::rules` | as `custom`: the decoded `F` is the intro rule `boink-kN-in`; the outro rule `boink-kN-out` has each `P%` at `(100 - P)%` |
| Measured values | `Spec::measures`, `blitzview.rs` `phases`, `clear_motion` | the names PROP of each `var(--boink-m-PROP)` in `F` (once each), found at parse. `phases` stops the old motion, makes a style pass, reads `resolved_style_value(PROP)` and sets the inline `--boink-m-PROP` before the play; the motion's end or stop removes it. `slide` uses the same list with its 7 variables |
| FLIP | `flip_play` | a moved element whose `data-boink-animate` spec is `keyframes`: `dx`, `dy` from the client rects (as `flip`), `sx = old width / new width`, `sy = old height / new height` (1 when the new size is 0; the record keeps the rect's size now). It plays when `dx` or `dy` is not 0 or the size changed. Inline `--boink-dx`, `--boink-dy` (`Npx`), `--boink-sx`, `--boink-sy`, then `animation: boink-kN-in <duration>ms <easing> <delay>ms 1 backwards` with `animation-composition: add`, one style pass. Any other kind plays as `flip` (a transition), as before |
| Stop, end | `stop_flip`, `end_kflip`, `finished_leaves` | 8.6.6 rules: a new FLIP of the element (or its leave) removes the running one before the new rects are read; at its end on the host clock in ms the element loses the animation and the four variables. No cancel trick is needed: an animation stops when its name leaves the `animation` list |
| Two animations | `write_anim` | the inline `animation` holds the built-in that plays and the `keyframes` FLIP as one list (`animation-composition: replace, add`). Stylo keeps an animation whose name stays in the list, so the outro, the intro and the FLIP of a revived item that moves (`builtin_gen_back`) play together |
| Counter | `motion::specs_in`, `apply_run` FLIP | `data-boink-animate` values are scanned at TEMPLATE too; a `flip` spec is not a built-in and does not count. A spec from an attribute hole registers at the FLIP record, before the batch's rules go to the documents. `builtin_gen`: `expect keyframes 4` |

Stylo patch 0010 (`../../platforms/blitz/patches/stylo/README.md`): Servo builds the
keyframes of a running animation again when the element's `animation` list changes, and took
the underlying value (for `add` and for the implicit 0% or 100% keyframe) from a style that
had the running animations in it. The FLIP of `#gb` in `builtin_gen_back` then held 40 px (its
own 20 px added to 20 px) when its intro started. Patch rule: a bug against the spec (Web
Animations 1 5.4.4: the underlying value is the value without the effect). The underlying
values now come from the style without the Animations level.

Deviations from the web: none in the values of the six scripts. Composition: Stylo has
`animation-composition` for Servo, so the delta is added to the element's own transform, as
`composite: add` on the web (unit test). A `keyframes` FLIP is a CSS animation, so the
CSS animation events of Q8 can fire at the element; the web's Web Animation fires none.

| Revert check (`.tmp/e2/mutants.py`, in the work tree; each run: host build, the host's unit tests `motion::`, `flip`, `keyframes`, the six `builtin_gen*` scripts; time limit 900 s) | What fails |
|---|---|
| `keyframes` is not a kind (`Spec::parse` gives None) | `builtin_gen`, `builtin_gen_revive` ...: `#gfade` opacity 1, not 0; 0 specs registered, not 4; unit tests `keyframes_kind`, `keyframes_flip_adds_and_scales` |
| `keyframes` without the rules of `custom` | `builtin_gen`: `#gfade` opacity 1, not 0.5; the two unit tests |
| No measured names (`var(--boink-m-PROP)` not set) | `builtin_gen`, `builtin_gen_revive`: `#gslide` height 0px, not 10px; `keyframes_kind` |
| `data-boink-animate` not scanned at TEMPLATE | `builtin_gen`: 3 specs, not 4; `specs_of_a_template`, `keyframes_flip_adds_and_scales` |
| The FLIP delta reversed (`new - old`) | `builtin_gen_flip`, `builtin_gen_leave`: `#ga` 60, not -60; `flip_reads_places_after_the_batch_before`, `keyframes_flip_adds_and_scales` |
| `keyframes` on `data-boink-animate` plays as `flip` (a transition) | `keyframes_flip_adds_and_scales` (no composition, no scale). The six scripts pass: their translate values are the same with a transition |
| A size change alone does not play | `builtin_gen_flip`: `#ga` none, not -60 (the mutant also broke the move test); `keyframes_flip_adds_and_scales` |
| `sx`, `sy` inverted (new / old) | `keyframes_flip_adds_and_scales` (the scripts do not change sizes) |
| Reduced motion ignored for a `keyframes` FLIP | `builtin_gen_reduce`: `#ga` -60, not none; `animating` true |
| A running `keyframes` FLIP is not stopped | `builtin_gen_flip`, `builtin_gen_leave`, `builtin_gen_back`: `#ga` -30, not 30, after the second reverse |
| A `keyframes` FLIP never ends on the host clock | `builtin_gen_flip`, `builtin_gen_leave`, `builtin_gen_back`: `animating` true at the end |
| No list: the FLIP replaces the built-in's `animation` | `builtin_gen_back`: `#gb` opacity 1, not 0.5 |
| No `animation-composition: add` | `keyframes_flip_adds_and_scales` (`matrix(1, 0, 0, 1, 0, 20)`, not `5, 20`) |
| Stylo patch 0010 reverted (underlying value from the style with animations) | `builtin_gen_back`: `#gb` 40, not 20 and 10 |

14 revert checks, all killed; 3 only by a unit test (the scripts do not change sizes or have
an own transform, and a transition gives the same translate values). The harness's 6-digit
comparison (below) is held by unit test `six_significant_digits` (`uiscript.rs`).

E3 on the desktop (`docs/ANIMATION_ENGINES.md` 13.8, 13.10): `tests/parity/engines/engines_desktop.roc`
and the 13 `engines_*` scripts pass in `scripts/blitz.sh ui` with the web's values and
no more host code (the built-ins of `html.Anim` are `keyframes` and `custom` on the wire; `flip`
is a `keyframes` FLIP). Stylo resolves `calc(var(--boink-dy) * 0.52 * 0.5)` in a `transform`
keyframe; no patch. Two findings:

- f32 text. Between two sampled keyframes (offsets 48% and 52%, f32 in Stylo) the value is
  `-14.999999` where the web writes `-15`. Browsers serialize a computed number to 6
  significant digits; Stylo writes the shortest f32 form. `expect css` now also accepts the
  value when each number matches at 6 significant digits (`uiscript.rs` `six_digits`). Not a
  Stylo patch: the f32 storage is Stylo's own choice, and the value is right to 1e-6.
- `engines_glide` leave step. The desktop records the old rects of every FLIP op from one
  style pass before the batch's first op (8.6.6), so after `#drop` `#ud`, `#uc`, `#ua` start at
  20, 20, 30 px (10, 15 at 100 ms). The web read `#ulist` after `#b2` went (10, 10, 20) until
  3533d86, which records before the batch as the desktop does; the script now has 20, 20, 30
  and passes here. `parity/flip/flip_batch` (that commit's script for this rule) also passes
  with no host change.

- Tests: `parity/builtin/builtin_gen`, `builtin_gen_revive`, `builtin_gen_reduce`,
  `builtin_gen_flip`, `builtin_gen_leave`, `builtin_gen_back` (the web's scripts and values,
  `tests/parity/builtin/builtin_desktop.roc`) in `scripts/blitz.sh ui`; unit tests
  `keyframes_kind` (`motion.rs`) and `keyframes_flip_adds_and_scales` (`blitzview.rs`).
- CI (one job at a time in the shared lock, in a clean work tree at 4d85b90 with this
  change): blitz-test 853 s (`CI_TIMEOUT=1500`, before the 600 s rule: `ui` 109 of 109, the
  host's unit tests 67 passed), blitz-window 64 s, `zig build boink-test` 97 PASS. Under the
  600 s cap: parity-web 50 s (54 scripts, 13 `engines_*`), `scripts/blitz.sh ui` in three
  parts (37, 37, 35 passed). At 3533d86: `engines_glide` (29 checks) and `flip_batch` (32
  checks), each its own capped job: pass. All pass.
- Not tested here: a `keyframes` FLIP in a secondary window; a `delay` (the scripts use 0);
  a frame of the FLIP rule other than 0% with the delta variables. E4 (below) adds scripts for
  the first two and for an element with its own transform.

### E4: per-kind code removed (2026-11-26)

Step E4 of `docs/ANIMATION_ENGINES.md`, the desktop half (section 18 there; the web half is
section 17, e9cd67c). Host only: no engine, op, ABI, Blitz or Stylo change (patch 0010 stays).
Since E6 every app sends `css` or a spec with `frames=` (`keyframes`, `custom`).

| Part | Where | What |
|---|---|---|
| Spec | `motion.rs` `Spec::parse` | reads no kind name, as `runtime.js` `spec()`: a spec with `frames=` is a `Spec` (its rules: the intro the frames, the outro mirrored; `var(--boink-m-PROP)` measured); one with none is `css` on t, in and out and no FLIP on `data-boink-animate`. Gone: `Kind`, the per-kind easings and closed states, `SLIDE_*`, `open`, `FlipSpec` |
| FLIP | `blitzview.rs` `flip_play`, `stop_flip`, `finished_leaves` | one play: the frames spec's intro rule as an inline `animation` with the four delta variables and `animation-composition: add`. Gone: the `flip` transition (inline translate, `transition: none` cancel and its extra style pass at a stop and at the end) |
| Report | `motion::not_played`, `Anim::spec`, `Blitz::take_reports`; `uiscript.rs` `settle`, `window.rs` | a spec with no frames that is not `css` (an old `fade ...`) plays nothing; one line per spec text, which fails a harness script (`check: animation: spec ... has no frames= and is not css ...`) and is printed by a window (`[host] check: ...`) |

Lines (code before `#[cfg(test)]`): `motion.rs` 318 to 198, `blitzview.rs` 1,857 to 1,794.

| Revert check (`.tmp/e4/mutant.sh` in the work tree; each a host build and the three new scripts in one 16 GB, 600 s scope) | What fails |
|---|---|
| No `animation-composition: add` for the FLIP (`write_anim`) | `parity/flip/flip_own`: `#o1` `matrix3d(..., 0, -20, 0, 1)`, not `matrix(1, 0, 0, 1, 5, -20)`, at every step |
| The FLIP ignores `delay` (`Spec::flip_animation` with 0 ms) | `parity/flip/flip_delay`: `#p1` -15 at 50 ms, not -20, and every later step |
| The FLIP record names the main window (`Op::Flip`: window 0 for the element's window) | `queue/flip_window`: the host aborts (exit 134) at the reverse in `#side` |
| A new window does not get the rules at its open (`open_window`'s `set_keyframes`) | none: `sync_keyframes` after the same batch writes the rules into every document whose host `<style>` is shorter than the rules, the new one too. An equivalent mutant; the line stays as the open's own guarantee |

3 of the 4 killed by a script; the fourth is equivalent. The mutant script touches the file it
puts back, so the next cargo build does not keep the mutant's `libhost.a` (a restored file
with its old mtime looked older than the build).

- Tests: `parity/flip/flip_delay`, `parity/flip/flip_own` (both hosts; part `#e4` of
  `tests/parity/flip/flip_{web,desktop}.roc`, out of the flow at the right under the `#size`
  part, so a click does not scroll the web runner's 300 px page; the 7 other flip scripts'
  `.expected` change only in their exit line, 4 more blocks), `queue/flip_window` (desktop only,
  `tests/blitz/queue/flip_window.roc`: a second document has one); unit tests
  `frames_decide_not_kinds`, `parse_fields_and_flags` (`motion.rs`),
  `frameless_specs_are_reported_not_played` (`blitzview.rs`).
- Gates (work tree at 1603a45 with this change; each job one `scripts/ci.sh` step in a 16 GB,
  600 s scope): blitz-host, blitz-test-1 (163 s; the host's unit tests 66 passed),
  blitz-test-2 (`ui` 115 of 115, `sets`, `allocs`), blitz-test-3 (`dev`, 142 s),
  blitz-window (63 s), blitz-release-smoke (382 s: also the dev specs tool of E6's
  `scripts/package-blitz.sh` fix, "new markup swapped in with no build"), parity-web (58
  scripts, with `flip_delay` and `flip_own`), sizes (every size equals the record; the host is
  not in it): all pass.

### Q3i: a block button fits its content (2026-11-26)

Desktop work queue item Q3i. **The spec.** HTML, Rendering, [15.5.3 Button
layout](https://html.spec.whatwg.org/multipage/rendering.html#button-layout) (fetched
2026-11-26); 15.5.4: "The button element, when it generates a CSS box, is expected to depict
a button and to use button layout." Button layout:

> If the element is a button element, then the 'display' property is expected to act as
> follows: If the computed value of 'display' is 'inline-grid', 'grid', 'inline-flex',
> 'flex', 'none', or 'contents', then behave as the computed value. Otherwise, if the
> computed value of 'display' is a value such that the outer display type is 'inline', then
> behave as 'inline-block'. Otherwise, behave as 'flow-root'. [...] If the element is
> absolutely-positioned, then for the purpose of the CSS visual formatting model, act as if
> the element is a replaced element. If the computed value of 'inline-size' is 'auto', then
> the used value is the fit-content inline size. For the purpose of the 'normal' keyword of
> the 'align-self' property, act as if the element is a replaced element.

15.1: "the term "expected" in this section has the same conformance implications as
"must"". The fit-content rule has no `display` condition, so it holds for `display: block`
(which acts as `flow-root`). It points to no other spec; fit-content is CSS Sizing 3's
`fit-content` size, which Taffy implements. The rule is in the layout model (the computed
value stays `auto`), not the UA stylesheet: a UA rule `button { width: fit-content }` would
show in `getComputedStyle` and be undone by an author's `width: auto`. So the fix is in
the Taffy glue.

**Browsers** (Playwright's headless Chromium, measured 2026-11-26; a 300 px container,
buttons with no padding or border around a 60 by 20 px block): a `display: block` button
60 px, centred by `margin: 0 auto` (x 120); `width: 100%` 300 px; an item of a column
flexbox or of a grid 300 px (stretched); a block button that is a row flex item 60 px; an
absolutely positioned button with `left: 0; right: 0` **300 px**; an `input type=submit`
with `display: block` its label's width. Firefox was not measured (no Gecko build here).

**Decision.** Block layout: a bug, patched (0053). Flex and grid: Chromium stretches, Blitz
already does; nothing to do. Absolute with both insets: the spec's "act as if ... replaced"
would shrink it, Chromium stretches it, Blitz stretches it; browsers differ from the spec
here, so Blitz's choice stands (patches README, "Not patched").

**0053** (patches README): `stylo_taffy`'s `StyleFlags::AUTO_INLINE_SIZE_FITS_CONTENT` makes
`size()` give `fit-content` for an `auto` inline size; blitz-dom sets it on a `button` or a
button `input` in `get_block_child_style`. Taffy's block algorithm then resolves it as an
author's `width: fit-content`.

**Tests.** blitz-tests `button_fit_content` (2 of its 4 tests fail without 0053; a mutant that
sets the flag for flex and grid items too fails the stretch guard). `queue/buttons`
(`tests/blitz/queue/buttons.roc`): the Chromium rects above for the block, centred, 100%,
column and grid buttons (the host was not run without 0053; blitz-tests measured 300 px for the same block button without it). The flip twins
(`tests/parity/flip`) drop `width: 100px` from `button`; their scripts click buttons by
their centres and read no button rect, and they pass on both hosts.

**Gates** (worktree on master `b582e68`, then rebased onto `8a1750e`, which changes boink, DVUI and docs files only): the desktop host build (`scripts/blitz.sh host`,
with 53 Blitz patches), then blitz-test-1 (`unit sched fiberpf scripted net real`),
blitz-test-2 (`ui sets allocs`: ui 116 of 116, all flip scripts and every pixel golden
unchanged) and blitz-test-3 (`dev`), each in one 16 GB, 600 s scope: all pass. The web half
of the parity check (`zig build host boink`, then `scripts/parity-web.sh` with ci.sh's roc
shim at `speed`, each capped the same way) passes, every flip script included.

### UR1: undo and redo in text fields (2026-12-01)

Neither Blitz nor parley 0.13.0 keeps a text history, so Blitz patch 0056 adds one per field:
`TextInputData::history`, an `Option<Box<TextHistory>>` (`node/text_history.rs`) that the first
edit creates. A step is the range an edit replaced, its old and new text and the selection
before and after, not a copy of the text. Every edit of the user goes through
`TextInputData::edit` (keys, macOS commands, IME events, pastes), which compares the text before
and after; every write of the value goes through `set_text`.

- **Steps.** Adjacent typing is one step, adjacent Backspaces one, adjacent Deletes one; a caret
  move, a pointer press, a blur, Enter, each word delete, a cut, a paste, a deleted selection and
  an IME composition are steps of their own or start one. A composition is one step from before
  its first preedit to its commit; winit sends an empty preedit before the commit (X11, Windows),
  so an empty preedit keeps the step open and the next edit of another kind closes it.
- **Entry.** `BaseDocument::undo_or_redo_text_input(node, redo)` (`events/keyboard.rs`): nothing
  in a disabled or `readonly` field or while composing; else one step, one `input` event, the
  caret scrolled into view, the accessibility node marked. Ctrl+Z, Ctrl+Shift+Z and Ctrl+Y call
  it (`undo_key`, by `shortcut_letter`: the key's letter in a Latin layout, the US letter of its
  position in another script). A later edit menu or accessibility action calls the same entry.
- **The app's writes.** The host marks the writes that answer an edit: the router records
  `answers: Some((window, target))` on the dispatches of an `input` or `change` event, the
  target's handlers and its ancestors' (`router.rs`), and `ui::run` calls
  `TextInputData::begin_answer` before such a dispatch and `end_answer` after its ops (and the
  writes queued while it ran) are applied, looking the field up again (`ui.rs` `answer`;
  versioned node ids: a removed field is not found). A `set_text` inside the mark moves the
  field's text under the top undo and redo steps (the edit and its answer are one step), and
  the selection the write left is the step's selection after (`TextHistory::answer`). Any other
  `set_text` with another text ends the history: a `keydown`, `click` or `submit` handler, a
  task (tasks run after `ui::run`, in the loop's turn or the harness's settle), a timer.
- **Late answers.** A window runs the app once per loop turn (`window.rs` `turn`), so several
  keys can come before the first answer; each answer joins the top step, so nothing is lost or
  doubled (blitz-dom `late_answers_join_their_edits`). Not run in a window.
- **Limits.** 1000 steps and 1 MiB of step text per field, its largest step not counted (a big
  paste takes no other step away); the oldest undo steps go first, then the redo steps.
- **Patch 0057.** Ctrl+A, C, X and V use `shortcut_letter` too (caps lock, other scripts);
  Ctrl+Shift+C and X do nothing in a text input, Ctrl+Shift+V pastes.
- **Not covered.** A real input method (ibus, fcitx), Wayland, Windows (cross-built only),
  macOS (Cmd+Z comes from `ACTION_MOD`, untested; an Edit menu on a macOS build would take
  Cmd+Z as the `undo:` selector before the key reaches the editor, and no selector is handled);
  edits through `with_text_input` (AT-SPI set-value) are writes and end the history (KT7b).

### KB2, KB9: implicit submission and `required` (2026-12-02)

Blitz patch 0058. Enter in a form control is HTML's implicit submission, with Chromium as the
reference where the spec leaves room (measured on the web runner: the same verdict lines on both
hosts).

| Case (Enter in a field) | Chromium | Blitz before | Blitz with 0058 |
|---|---|---|---|
| default button disabled | nothing | submit | nothing |
| one field, no type, no button | submit | submit | submit |
| two fields, no type, no button | nothing | submit | nothing |
| login form (text, password, submit button) | click, submit | nothing | click, submit |
| first submit button after a `type=button` one | that button's click, submit | submit, no click | that button's click, submit |
| button outside the form (`form` attribute) | click, submit | submit, no click | click, submit |
| checkbox, radio, range, date with a submit button | click, submit | nothing | click, submit |
| checkbox, no submit button | nothing | nothing | nothing |
| `required` field empty (Enter or click) | click, no submit, focus to the field | Enter: submit with no click; click: click, submit | click, no submit, focus to the field |
| `required` filled, checkbox checked, radio group checked | click, submit | click, submit | click, submit |
| `novalidate` on the form, `formnovalidate` on the button | click, submit | click, submit | click, submit |

- **Default button.** `BaseDocument::default_button`: the first submit button in tree order whose
  form owner is the form (a whole-document walk, on Enter only). Enter queues a synthetic click
  at it; its activation behaviour (`handle_click`) submits the form, so the app's `on_click` runs
  first. A disabled one submits nothing. With no submit button, the form is submitted only from
  its one field that blocks implicit submission.
- **Which control.** A text editor's Enter (as before) and, new, Enter on an `input` with no
  editor: checkbox, radio, range, date and the other date and time types. Not a button (Enter
  clicks it, 0009), file or color (their chooser), nor with Ctrl, Alt or Meta.
- **Type state.** `input_type_state`: the keyword in ASCII lower case; missing or unknown is Text.
- **Validation.** `request_form_submit` (the click of a submit button and implicit submission
  both come here) checks `required` before it queues `submit`, unless `novalidate` or
  `formnovalidate`; the first control that is missing a value takes the focus (and, with 0061,
  is scrolled into view). No `invalid` event, no message (Chromium shows a bubble), and no other
  constraint: the
  limits are in `docs/RECIPES.md` recipe 5 and the patches README, 0058.
- **Host.** Nothing new: the router dispatches the `submit` and `click` Blitz sends (`router.rs`).
  `m3/signup` expected the old submit past a disabled button; it now expects nothing, then a
  submit once the button is enabled.
- **Tests.** Specs `tests/parity/specs/submit_enter.scm` and `submit_required.scm` on
  `tests/parity/submit/app.roc` (web and Blitz, the same verdict), blitz-tests
  `implicit_submission`, Blitz mutants of 0058 (each fails `implicit_submission`) and five app
  mutants in `scripts/spec-driver.sh`.

### PS1, IM1: a paste and a canceled composition (2026-12-02)

A paste reached the field as an IME commit (`UiEvent::Paste` in the event driver), past what a
key does around an edit: a one-line field kept the line breaks of the pasted text, a number
field took any text, the caret stayed where the field was scrolled (scroll 0 against 3674 px
after typing the same text), and the accessibility node was not marked, so the incremental
AccessKit update kept the old value. Blitz patch 0059:

- **What a field takes.** `user_text` (`node/text.rs`) is the one rule for text the user
  inserts: typing, a paste, an IME commit. Measured in Chromium 156 (a paste by Ctrl+V and
  `Input.insertText` alike): a one-line field (text, search, password, email, tel, url, number,
  an untyped input) drops the line breaks at the end and makes each other line break, CR LF,
  CR or LF, one space (`"a\r\nb"` gives `"a b"`, `"\n a \n"` gives `"  a "`); a tab stays.
  A textarea makes CR LF and CR an LF. A number field keeps only 0 to 9, `.`, `e`, `E`, `+` and
  `-` (`"12abc"` gives `"12"`, `"1,5"` gives `"15"`); text with nothing it takes only deletes the
  selection, with an `input` event, and changes nothing at a caret, with none. The field knows
  it is a number field from `TextInputData::is_number`, set where its editor is made.
- **The paste.** `BaseDocument::paste_text` (`events/ime.rs`): the commit, then the caret
  scrolled into view and the accessibility node marked, as `handle_dom_event` does for a key.
- **A canceled composition.** A preedit over a selection deletes the selection (parley's
  `set_compose`). When the composition ends with no commit, an empty preedit (the X11 and the
  Windows cancel) or the IME disabled, the text is without the selection. Chromium sends
  `input` then (`insertCompositionText` with no data); Blitz sent none, so the model kept the
  old text. `TextInputData::edit` now makes the end of a composition an `input` when the text
  differs from the text before its first preedit; with no selection it does not, and no event
  is sent. Chromium also sends `input` for each preedit; Blitz sends none while it composes
  (the preedit is not in the value), and the model gets the text at the commit or the cancel.
  In winit's order, an empty preedit before the commit, a composition over a selection now
  sends two `input` events, the second with the commit's text; the undo step stays one.
- **Tests.** blitz-dom `user_text_as_chromium_takes_it`,
  `a_composition_canceled_over_a_selection_is_an_input`,
  `a_commit_of_nothing_a_number_takes_only_deletes_the_selection`; blitz-tests `text_paste`
  (5 tests, each fails without 0059); the spec `tests/blitz/m3/paste.scm` (LF, CR and CR LF
  into each one-line type and a textarea, a number field, the model after each; an empty
  preedit and a disable over a selection; no selection).
- **Not covered.** A real input method; the value sanitization of a number or email field
  (the value is the text shown; RECIPES recipe 5); a macOS `insertLineBreak:` command, which
  inserts a line break also in a one-line field.

### JF1d: what a field shows after an edit (2026-12-02)

The render law for fields (BOINK_CONSOLIDATE JF1d, RECIPES recipe 5; `host/src/fields.rs`). The
engine writes a hole only when its value changes, so after a refused edit (the handler gives the
model back) nothing is written and the field kept the user's text. The host now shows the
model's value itself, under rule B: only an edit that a handler of the field itself answered.

- **The model's values.** The applier keeps, per element, the last PROP or BOOL of each hole
  (`Fields::holes`). A mount skips the write of a false boolean hole, so the engine sends a HOLE
  op for it (`falseHole` in the shared engine, called only for a host that has it; no DOM write,
  not counted as an op, not in `--boink-ops`).
- **The batch.** The router adds `Pending::Edited` for each `input` and `change` target and for
  a `details` whose first `summary` was clicked, and each `Pending::Dispatch` names the element
  whose listener it is (`at`). `ui::run` collects them; after the batch, each edited field with a
  live handler of its own for `input`, `change`, `click` or a key event runs `fields::show`. The
  undo answer of a text field opens at its first answering dispatch (or at the show) and ends
  after the show, so the batch's writes and the show join the edit's step.
- **The show.** A text field whose text differs from the model's gets the model's text through
  `set_text` (nothing while it composes, nothing when a later edit of the same pass changed it,
  that is, the text is neither the model's nor the edit's), then its selection: the one from
  before the key (`Fields::before`, taken in `ui::deliver` for a key, IME or paste event, kept
  through a composition) when the model's text is the text from before, else a caret at the
  edit's distance from the end, on a character boundary. Boxes get the model's `checked` (a
  radio its whole group: `name`, form owner, tree), any other element its boolean holes (`open`).
- **Composition.** A PROP `value` while the field composes, or after a cleared preedit in the
  same pass, sets only the attribute and is held. `ui::end_pass` (after the window's turn, after
  a harness step's events) ends what ended in the pass: a cleared preedit with no commit shows
  the held value (caret at its end; outside any answer, so the history ends), a commit drops it
  and ends the history (Blitz patch 0060, `TextInputData::end_history`).
- **Origin.** The caret rule after a transformed edit (a caret at the edit's distance from the
  end; RECIPES recipe 5) is the same rule as the caret shift of `writeValue` in Joy's
  `runtime.js`, and deciding a cleared preedit only after the current pass is the same approach
  as Joy's `compositionend` handling. Joy is under the Apache License 2.0: see
  `THIRD_PARTY_NOTICES.md` and `licenses/joy/README.md`.
- **Not covered.** A window delivers several keys of one pass before their batches run: each
  batch but the last finds the text changed and leaves it, and the last one answers them all.
  `select` has no user edit on Blitz yet (DF1).
### KB4: keys scroll, the focus is scrolled into view, scrollers are Tab stops (2026-12-03)

Blitz patch 0061. Before, no key scrolled the page or a box, Tab moved the focus to an element
below the fold and left it there, and a scrolling box with no focusable element in it could not
be reached from the keyboard. Each rule is Chromium 156's, measured in the sandbox (167 cases:
`scripts/hidden-display.sh` with no X server, Playwright's real key presses, an 800 x 600
viewport).

| Case | Chromium | Blitz before | Blitz with 0061 |
|---|---|---|---|
| ArrowDown, ArrowUp, ArrowRight on the page (from 400) | 440, 360, x 40 | 400 | 440, 360, x 40 |
| Page Down, Space, Page Up, Shift+Space (from 400; viewport 600) | 925, 925, 0, 0 | 400 | the same |
| End, Home, Ctrl+End, Ctrl+Home | the end, 0 | 400 | the same |
| Shift, Ctrl, Meta with an arrow; Shift or Ctrl with Page Down; Shift+End | nothing | nothing | nothing |
| Alt+ArrowDown | a page (Playwright sends no system key flag; on Linux Alt+key is a system key and does not scroll) | nothing | nothing |
| a focused box (100 px), from 50: ArrowDown, Page Down, End | 90, 137, its end; the page stays | 50 | the same |
| the box at its end: ArrowDown, Page Down | the page 40, 525 | nothing | the same |
| a click on a box, then ArrowDown | the box 40, nothing focused | nothing | the same |
| a button in a box: ArrowDown, Page Down, Space | the box 40, 87; Space presses | nothing | the same |
| focused text field: arrows, End, Space; Page Down | no key scroll (the caret is revealed); the page | nothing | no key scroll; the page |
| `textarea` | kept; Page Down with the caret on the last line (an empty one too) scrolls the page | nothing | every key kept |
| `select` | every key kept | nothing | the same (the `select` does nothing with them) |
| range: arrows, Page Down, End; Space | kept; the page | nothing | the same (the range does nothing with them) |
| button, checkbox, radio, file input, summary: Space; other keys | kept; the page | nothing | the same |
| link, `tabindex=0` div | every key scrolls | nothing | the same |
| a prevented keydown | nothing | nothing | nothing |
| Tab to b1 (800 to 830), b2 (1500), back to b1, b3 (590 to 620) from 1215 | 515, 1215, 515, 305 | 0 | the same |
| `focus()` on b3 from 0 (partly in view) | 20 | 0 | 20 |
| a click on b3 where it shows | 0 | 0 | 0 |
| a button at 600 in a box at 1500 | the box 561, the page 1250 | 0, 0 | 560, 1250 (the button 20 px, not 21) |
| box with no focusable child, Tab from the button before it | the box | the button after it | the box |
| its child `tabindex=-1`, disabled or `display: none` | the box | the button after | the box |
| a box that does not overflow; `overflow: hidden`; `overflow: scroll` with no overflow; `tabindex=-1` | not a stop | not a stop | not a stop |
| `overflow-x: auto` overflowing across | a stop | not | a stop |
| nested boxes with text | the inner box | not | the inner box |
| a click on such a box | not focused | not focused | not focused |
| keys, smooth or not | animated (about 700 ms for End); the focus scroll follows `scroll-behavior` | - | at once; the focus scroll of the viewport follows the root's `scroll-behavior` |

- **Keys.** `handle_scroll_key` (`events/keyboard.rs`), after the activation keys and implicit
  submission in the keydown's default action, maps the key to an axis, a direction and a step
  (`KeyScrollStep`: a line, a page, the document), unless the focused element takes it
  (`takes_scroll_key`). `BaseDocument::scroll_by_key` (`scrolling.rs`) walks from the focused
  element, else `mousedown_node_id`, up the DOM parents to the first scroll container that can
  still move that way (a user scroll: `overflow: auto` or `scroll`) and moves it by 40 px, by
  `floor(0.875 * round(clientHeight))` (Chromium's `ScrollableArea::PageStep`) or to its end; the
  whole step goes to that box (Chromium latches the keyboard scroll to one scroller). With none,
  the viewport. Instant (`ScrollBehavior::Instant`), through the one scroll primitive `scroll`,
  so the `scroll` event follows.
- **Focus.** `set_focus_to` (Tab, `focus()`, an accessibility focus, the focus of a blocked
  `required` submit, autofocus) keeps the element in `focus_reveal`; `resolve` scrolls it into
  view after layout (`scroll_focus_into_view`): each scroll container on the containing block
  chain, innermost first, then the viewport (not for a fixed box). Each axis as Chromium's
  `ScrollAlignment::CenterIfNeeded` (`GetScrollOffsetToExpose`, `reveal_delta`), and the rect
  passed on is the part of the element each box shows. Every focus that a pointer gives
  (`focus_to(.., false)`: pointerdown, a click on a text field, a checkbox, a summary, a label's
  control, a sub-document) scrolls nothing, as Chromium's mouse focus.
- **Tab stop.** `is_focusable_scroller`: an element with no `tabindex`, not the root, a scroll
  container whose user scroll range is not empty on an axis, rendered and not inert, with no
  descendant that is sequentially focusable (or is such a box itself). The Tab walk asks
  `is_sequentially_focusable` (its focusable test or this), `set_focus_to` and the focus fixup
  `can_focus_now`, so `focus()` focuses the box and it loses the focus when its content no longer
  overflows. The pointer's focus walk does not ask it: a click does not focus the box, and the
  keys then scroll it as the box of the last press. The test walks the box's descendants on each
  Tab past it; no cache.
- **Host.** Nothing new: the router sends a box's `scroll` event to the app ("TOP HEIGHT") as for
  a wheel, and `Ctx.focus!` and the spec host's `focus` and `press LOC` call `set_focus_to`, as
  the web's `focus()`.
- **Limits** (`docs/RECIPES.md` recipe 5): the keys scroll at once; no caret reveal (a text field
  scrolled out of view stays out of view as the caret moves); a box with `scroll-behavior: smooth` moves at once
  for the focus (one scroll animation at a time in Blitz); a `textarea` keeps Page Up and Page
  Down also where Chromium passes them on, with the caret on its first or last line (Blitz's
  editor does not say whether a key moved the caret). A radio button with others in its
  group keeps the arrows (they move the selection, KB8, 0062); a range and a `select` keep
  their keys and use them (DF3, 0063; DF1, 0065).
- **Tests.** Spec `tests/parity/specs/key_scroll.scm` on `tests/parity/keyscroll/app.roc` (web
  and Blitz, the same verdict), blitz-tests `keyboard_scroll` (12), 30 Blitz mutants of 0061 (each
  fails `keyboard_scroll`) and app mutants in `scripts/spec-parity-mutants.txt`.

### KB8, KB10: radio groups by the keyboard, and `autofocus` (2026-12-03)

Blitz patch 0062 and the host's blitz-dom feature `autofocus`. HTML leaves the keys of a radio
group and its Tab stop to the user agent; Chromium is the reference (156, measured on 102 radio
cases, 15 autofocus cases and 53 cases of the arrows' scroll and the scroll into view in the
sandbox, `.tmp/probe` of the work tree; the specs below give
the same verdict lines on the web runner).

| Case | Chromium | Blitz before | Blitz with 0062 |
|---|---|---|---|
| Tab into a group, none checked | its first radio button, then out of the group | every radio button | its first, then out |
| Shift+Tab into a group, none checked | its first radio button | its last, then each one | its first |
| Tab into a group with a checked one | the checked one only | every radio button | the checked one only |
| the checked one disabled, hidden or `tabindex="-1"` | the first sequentially focusable one | every focusable radio button | the same as Chromium |
| ArrowDown, ArrowRight / ArrowUp, ArrowLeft | the next / previous radio button of the group focused and checked: `click`, `input`, `change` | nothing | the same as Chromium |
| an arrow past the last / first one | the first / last one | nothing | the same |
| a disabled, hidden or inert radio button | passed over | nothing | passed over |
| `dir="rtl"` | ArrowLeft and ArrowRight swap | nothing | they swap |
| Ctrl, Alt, Meta with an arrow; Shift | nothing; Shift as without it | nothing | the same as Chromium |
| the same name in another form | another group | one group (a click unchecked the other form's) | another group |
| a name in another case | another group | another group | another group |
| radio buttons with no name | each a Tab stop; the arrows move among them and check one without unchecking the other | each a Tab stop; nothing | each a Tab stop; the arrows scroll the page (HTML: in no group) |
| an arrow on a radio button of a group (page scrolled to 400) | the selection moves; the page stays | the page scrolls 40 (0061) | the selection moves; the page stays |
| an arrow on one alone in its group, or whose others are disabled or hidden | the page scrolls 40 | the same | the same |
| an arrow to a radio button out of view | it is centred (1738 for one at 2008) | nothing | it is centred |
| two `autofocus` fields | the first takes the focus | nothing (the feature is off) | the first |
| the first disabled, hidden or not focusable | the next one | nothing | the next one |
| a `tabindex="-1"` element with `autofocus` | it takes the focus | nothing | it takes the focus |
| one inserted later, after one took the focus (also after it lost it) | nothing | nothing | nothing |
| one inserted later, while none did and nothing has the focus | it takes the focus | nothing | it takes the focus |
| one inserted later, the focus on an element | nothing | nothing | nothing |
| the field out of view, at load or inserted later | it is centred (1719 for one at 2008) | nothing | it is centred |
| `autofocus="false"` | it takes the focus | nothing | nothing (Blitz's choice for Dioxus) |

- **Group.** `in_same_radio_group` (`form.rs`): both radio buttons in the document, the same
  form owner (the `controls_to_form` map, so a `form` attribute counts) and the same non-empty
  name. A click checks through `check_radio`, which unchecks only the group (before,
  `toggle_radio` unchecked every element of that name in the document).
- **Arrows.** `handle_radio_arrow_key` (`events/keyboard.rs`), a default action of `keydown`:
  a handler that prevents the key stops it. The radio button reached gets the focus
  (`set_focus_to`, scrolled into view), then a synthetic click, so the app's `on_click` runs
  before `input` and `change`, as in Chromium. `radio_arrow_target` finds it; KB4's
  `takes_scroll_key` asks it too, so the radio button keeps the arrow only when there is one to
  move to, and the page scrolls otherwise, as Chromium's `RadioInputType::HandleKeydownEvent`
  leaves the event unhandled when no other radio button of the group can take the focus.
- **Tab.** The Tab walk's test is KB4's `BaseDocument::is_sequentially_focusable`;
  `is_radio_tab_stop`, in its first operand (the scroller clause stays as it is), keeps one stop
  per group.
- **Autofocus.** The candidates are the elements with the attribute inserted into the document,
  in insertion order, while no candidate took the focus. When a mutation is flushed, the first
  that can take the focus (a focusable area, rendered, not inert) takes it, unless the focus is
  already on an element; then later ones are ignored. It takes the focus by `set_focus_to`, so
  it is scrolled into view as Chromium does. The `focus` event of the first render
  reaches the app's handler in the next loop turn or harness step (`ui::run_queued_events`), as
  the animation events do.
- **Tests.** Specs `tests/parity/specs/radio_keys.scm` (`tests/parity/radio/app.roc`) and
  `autofocus.scm` (`tests/parity/autofocus/app.roc`), web and Blitz, one verdict; blitz-tests
  `radio_group_keys` (9), `autofocus_candidates` (7) and two of `keyboard_scroll`, 14 of them
  failing without 0062 (on the series to 0061), and 22 mutants of 0062 each killed by one; app mutants of the specs in `scripts/spec-driver.sh`; the
  `keys` check of `blitz-a11y` (`tests/blitz/a11y/keys.roc`: in a real window, the autofocus
  field has the focus at the start, the first real key goes to it, ArrowDown checks the next
  radio button).
- **Not covered.** A `dialog`'s focusing steps (Blitz has no `showModal`; `packages/ui` dialogs
  use `Ctx.focus!`). Arrows among radio buttons with no name (Chromium's behaviour leaves two
  checked). A Tab or arrow key walks the document once per radio button it meets.

### DF6: modal dialogs, the top layer and inertness (2026-12-03)

Blitz patch 0064 and the host's `Host.call!` kind 59. `Ctx.show_modal!` and `close_modal!`
(say! kinds 7 and 8) fell to `_ => {}` in `platforms/blitz/main.roc`: no modal, no error (the
JFP probe's `fx_modal`). HTML defines `showModal()`, `close()`, the top layer, the "blocked by a
modal dialog" inertness and the close request of Escape; Chromium 156 is the reference where
HTML leaves a choice or Chromium differs from it (measured in the sandbox in an 800 x 600
viewport, `.tmp/probe/chrome.mjs` and `chrome2.mjs` of the work tree, 60 cases).

| Case | Chromium | Blitz before | Blitz with 0064 |
|---|---|---|---|
| `show_modal!` | `open` set, `:modal`, the dialog centred (`position: fixed`, 365,246 70x109 for a short text), the page inert | nothing | the same as Chromium |
| the focus at the open | the first descendant with `autofocus` that can take the focus (nested too), else the first one that can take it (`tabindex="-1"` too; disabled and hidden ones passed over), else the dialog | nothing | the same |
| `autofocus` on the dialog itself | ignored (HTML says the dialog) | nothing | ignored, as Chromium |
| an `autofocus` in a closed dialog inside | passed over | nothing | passed over |
| the element focused at the open, out of view in the dialog | scrolled into view in the dialog | nothing | the same |
| a click on the page or the backdrop | `pointerdown` and `click` at the dialog, which takes the focus; nothing on the page | the page's handler | the same as Chromium |
| `focus()` on a page element | refused | it takes the focus | refused |
| Tab, Shift+Tab | round the dialog's elements, with one stop in the browser's UI (`body`) | round the page | round the dialog's elements (no browser UI) |
| no focusable element in the dialog | the dialog, then the browser UI | nothing | the dialog |
| Escape | `keydown`, `cancel` (cancelable) at the dialog, then the focus back to the opener (`blur`, `focus`), then `close` | nothing | the same order |
| a canceled `cancel` | the dialog stays open; a third Escape in a row without a user activation closes it (an anti-abuse rule) | nothing | the dialog stays open, every time |
| a canceled Escape `keydown` | no `cancel` | nothing | no `cancel` |
| Escape on an `open` dialog that is not modal, or after `open` was removed | nothing | nothing | nothing |
| `close_modal!` | focus back to the opener, not scrolled into view (the page stays at 1500), then `close` | nothing | the same |
| the opener removed meanwhile | the focus on `body`, then `close` | nothing | no focus, then `close` |
| the focus in a second modal when the lower one closes | it stays there | nothing | it stays (the opener is inert) |
| a second modal from the first | over it; Escape closes the top one, the focus goes back into the first | nothing | the same |
| `show_modal!` on a modal dialog | nothing (no focus change) | nothing | nothing |
| `showModal()` on an `open` dialog that is not modal | `InvalidStateError` | nothing | refused (`ShowModalError::OpenNotModal`); the host removes `open` first, as `runtime.js` does |
| `open` removed by the view | hidden, still `:modal`, the page still inert | nothing | the same; `close_modal!` then closes it (TC4) |
| the dialog removed from the page | out of the top layer, no `close`, the page live, the focus on `body` | nothing | the same, no focus |
| `display: none` from the author | still modal, the page inert | nothing | the same |
| `<form method="dialog">` | closes the dialog; the focus goes back | the form submitted (the host prevented it) | the same as Chromium |
| `::backdrop` | `rgba(0, 0, 0, 0.1)` over the viewport (229 over white); the author's colour; a gradient | nothing | its `background-color` (229; the author's colour); no gradient |
| a `position: fixed` box with `z-index: 2147483647`, an ancestor with `opacity` or `overflow: hidden` | under the dialog; the ancestor's effects not applied | nothing | the same as Chromium |

- **Top layer.** `NodeTree::top_layer`, a stack of dialogs. `show_modal` pushes the dialog
  and sets its `MODAL` element state, which `:modal` matches (`stylo/dom.rs`), so the UA
  sheet's `dialog:modal` rules (`position: fixed`, the inset and size) apply. `close_dialog`
  takes it off. A flush of the mutator drops a dialog that left the document
  (`prune_top_layer`).
- **Inertness.** `Node::is_inert` (patch 0050's check) is true for a node outside the
  topmost modal dialog (`NodeTree::modal_blocker`). Every path that asks it follows: the hit
  test, `can_focus_now` (focus by code, the focus fixup, `autofocus`), KB4's Tab walk and its
  scroller stop, KB8's radio arrows, a click's focus and the AccessKit Focus action. The
  accessibility tree is built again when the top layer changes, and a modal dialog gets the
  modal state (`set_modal`, patch 0010). Tests: blitz-tests `modal_dialog`
  (`the_document_outside_the_modal_is_inert`, `tab_stays_in_the_modal`,
  `the_radio_arrows_and_the_tab_walk_pass_over_the_inert_page`,
  `a_click_on_the_backdrop_reaches_the_dialog`) and the `dialog` check of `blitz-a11y`.
- **Paint and hit order.** `paint_scene` paints the document without the top layer's dialogs
  (`render_element` skips a modal node), then each dialog, bottom first: a viewport-sized
  rectangle of its backdrop's `background-color`, then the dialog where the root element
  places a box it hoists (`hoisted_child_position`), clipped to the viewport only. The hit
  test asks the top layer first (`hit_top_layer`): the topmost dialog with a box answers
  with its content or with itself (the backdrop). The backdrop's style is computed lazily
  after the style pass (`resolve_backdrops`; Stylo's `::backdrop` is a lazy pseudo-element).
- **Focus.** The dialog focusing steps pick the element (`dialog_focus_delegate`), which
  takes the focus by `set_focus_to`, so it is scrolled into view. The focus goes back by
  `focus_to(previous, false)`, not scrolled, as Chromium does; HTML runs the focusing steps
  for it after a modal, which an inert opener refuses.
- **Escape.** `handle_escape_key`, the first of the `keydown` default actions (a canceled
  keydown does not get there) queues `cancel` at the topmost modal dialog when it
  has `open`; the default action of `cancel` closes it. Both events go to the app (`on("cancel")`,
  `on("close")`), neither bubbles.
- **Host.** `main.roc` sends kinds 7 and 8 as `Host.call!` kind 59 (0 show, 1 close).
  `ui::apply_after` runs it after the update is applied, as `Ctx.focus!`, with the steps of
  `runtime.js` (TC4): a show on a dialog that is not modal removes an `open` the view set,
  then shows it; a close on a dialog that is open or modal sets `open` again when the view
  removed it, then closes it. The events it queues (focus, blur, close) go to the app at
  once. A `submit` with the dialog method is not prevented unless a handler takes it, so the
  form closes its dialog.
- **Tests.** Specs `tests/parity/specs/modal_dialog.scm` (the open, the backdrop click,
  Escape, TC4's second open, nested modals, the dialog form, Tab, a prevented Escape,
  `:modal` styling) and `modal_jfp.scm` (the JFP probe's `fx_modal`), on the app
  `tests/parity/modal/app.roc`, and `examples/modal_l3/specs/modal.scm` (was web only), web and
  Blitz with one verdict; blitz-tests `modal_dialog` (26 tests; 21 mutants of 0064's code, each killed by one); host mutants
  `modal-ignored` and `modal-close-guard` in `scripts/spec-driver.sh`, and three app mutants
  in `scripts/spec-parity-mutants.txt` (both runners); the release host library grows by
  78,192 B (dist, no debug info: 55,015,600 to 55,093,792 B); the
  `dialog` check of `blitz-a11y` (`tests/blitz/a11y/dialog.roc`: the dialog role and the modal
  state, the page's button not focusable until the dialog closes).
- **Limits.** `::backdrop` paints its `background-color` only, not a gradient, an image or a
  border. A transformed or filtered ancestor stays the dialog's containing block, and its
  transform is not applied to the dialog in the top layer. Chromium's limit on repeated
  canceled `cancel` events is not taken: a `cancel` handler that prevents keeps the dialog
  open every time. `returnValue` is not kept. Tab has no stop outside the dialog (Chromium
  stops once in its own UI). A held Escape's repeats are each a close request.
- **Crash fixed.** `Node::absolute_position` unwrapped the containing block a box kept from
  its last layout: a closed dialog's content keeps it, and its anonymous blocks are gone, so
  the focus events of a second `show_modal`, dispatched before the next layout, panicked
  (the spec's second open). It stops at a containing block that is no longer in the tree, as
  `hoisted_child_position` does (blitz-tests `a_dialog_opens_again_after_its_content_was_laid_out`).
- **Found.** Blitz's `get_client_bounding_rect` gives an element in a `display: none` subtree
  the rect it had when it was shown (its last layout); the spec runner's visibility now checks
  the ancestors' `display` (`specsteps.rs` `has_box`), and Blitz is not patched for it.

## 13. Risks

| Risk | Mitigation |
|---|---|
| Blitz is beta; Stylo breaks monthly; winit is a beta pinned exactly | pin a git rev; monthly rebase with the headless suite as the gate; patches kept small and upstreamed |
| Scheduler port (4.9k lines) regresses R1–R18 behaviour | port against the existing scheduler suites first (M1), before any rendering |
| Large DOMs: O(n) `resolve` | engine culling (M5); host resolves only after changes; perf pass (12): incremental construction and rounding (patches 0016–0018), so a change costs its path's siblings. What stays (per-sibling passes, the mount, tables): `docs/BOINK_SIGNALS.md` 8.1, D1 to D6. The engine side of an update (which holes run, the keys call): `docs/BOINK_WRITES.md` |
| Missing `submit`/`change`/`select`/placeholder | patched in M3 (`platforms/blitz/patches/blitz`); `Select` component in M5 |
| compiler-rt or symbol clashes between Roc, Zig, Rust on some target | checked in M0 on Linux and again in M7 per OS; fallback `-fno-stack-check` or a port (2.9) |
| GPU driver problems on user machines | wgpu GL fallback; `BOINK_RENDERER=cpu` |
| IME on Wayland compositors varies | manual checklist per release; Blitz's IME tests headless |
| Accessibility tree quality of Blitz | AT-SPI checks in M6; fixes upstream |


### DF3: `<input type=range>` (2026-12-03)

Blitz patch 0063 (`blitz-dom/src/range.rs`, the keys in `events/keyboard.rs`, the pointer in
`events/pointer.rs`, `draw_range` in `blitz-paint`), and two host changes: `router.rs`
`value_of` gives a range's sanitized value, and `a11y.rs` sets a range's value for AT-SPI
`SetCurrentValue`. HTML gives the value's rules; Chromium (156, measured on 197 cases in the
sandbox, `.tmp/probe` of the work tree) is the reference for the keys, the pointer and the size.
The design (`.tmp/design/dfc.md` section 2) differed from Chromium where the table says so.

| Rule | Chromium | Blitz before | Blitz with 0063 |
|---|---|---|---|
| no `value` | the middle on a step: `50`; 2 to 8 step 3 `5`; 0 to 10 step 3 `6` (of two steps the greater); 0 to 9 `5` | `""`, an empty box | the same as Chromium |
| `value` out of the bounds, no number, `+3` | clamped (`200` is `100`); the middle | the attribute as it is | the same as Chromium |
| `value` off a step | the nearest step from the step base, `min`, else the `value` attribute (`3.4` with no `min` stays `3.4`; with `min=0` it is `3`) | the attribute | the same as Chromium |
| `max` under `min` | the maximum is the minimum | | the same |
| `min`, `max`, `step` set one by one after the type, no `value` (a view's attributes) | the value is kept at each change and sanitized again (`SetNonDirtyValue`): type, then 2, 8 and step 3 give 8 (from 50), where HTML recomputes the default, 5 | | 5, as HTML says (the order never matters; `tests/parity/range/app.roc` writes the bounds before the type, so both give 5) |
| ArrowRight, ArrowUp / ArrowLeft, ArrowDown | + / - the step; with any modifier; `input` then `change`; nothing at an end | nothing | the same as Chromium |
| `direction: rtl` | ArrowLeft and ArrowRight swap; ArrowUp still adds | nothing | the same (the design: no rtl flip) |
| Page Up, Page Down | a tenth of the range, at least the step, then on a step (step 7 of 0 to 100: 49 to 56) | nothing (KB4: no scroll) | the same as Chromium (the design: the same) |
| Home, End | the minimum, the last step under the maximum (0 to 10 step 3: 9) | nothing | the same as Chromium |
| `step=any` | the arrows a hundredth of the range (0 to 1: 0.5 to 0.51), the page keys a tenth | nothing | the same |
| a held key | `input` and `change` at each repeat | nothing | the same |
| a prevented `keydown` | nothing | nothing | nothing |
| a press on the track | the thumb's centre at the pointer: half of the 16 px thumb from each end of the content box is an end (129 px box: x 2 is 0, x 64.5 the middle, x 121 the maximum); `input`, then the focus | the focus only | the same as Chromium |
| a press on the thumb (16 px across its centre) | no change; the moves after it put the thumb's centre at the pointer (no grab offset) | the focus only | the same as Chromium |
| a drag | an `input` per change, also outside the range (below it, past its ends); `change` at the release when the value is not the one before the press; then `click` | nothing | the same as Chromium; the `click` goes to the element under the pointer (no capture) |
| the secondary button | the focus, no change | the focus | the focus, no change |
| a prevented `pointerdown` | no change, no focus | | the same |
| disabled | no focus, no key, no press, no `click` | no `click` (0022) | the same as Chromium |
| `readonly` | does not apply: the keys move it | | the same |
| size | 129 x 16 px, margin 2 px, no border or padding | an empty inline box with the input border | the same as Chromium |
| paint | an 8 px track with round ends 2 px in from each end, the accent (`#0075ff`) up to the thumb, `#efefef` with a `#b2b2b2` edge after it; a 16 px thumb in the accent; disabled `#cbcbcb` | nothing | the same shapes; the accent is 0033's (`accent-color`, else `color`), so a range with no `accent-color` is in the text color |
| accessibility | slider, value, min, max (the `max` attribute, not the last step); `aria-valuenow` takes the value's place | slider, no value | the same; the step, and the SetValue action |

- **Value.** `RangeInput::of` reads the attributes on every read, so the order in which the
  engine writes `value`, `min`, `max` and `step` does not matter (the JF1 case). The user's
  value is in the element (`SpecialElementData::RangeValue`), not in the attribute: the render
  law compares the attributes with the static render, and a value the user gave a range that
  the model does not hold must not fail it (as a browser's dirty value flag). A write of the
  `value` attribute (the engine's `Op::Prop`) takes the user's value's place, as a write of a
  text field's value does in Blitz. The design said "the `value` attribute on every read"; the
  law made this change. Numbers are rounded to 15 significant digits after each step, as
  Chromium's decimal arithmetic gives `0.61` for `0.51 + 0.1`.
- **Keys.** `handle_range_key`, a default action of `keydown`, after the radio arrows. KB4's
  `takes_scroll_key` already keeps every scroll key but Space on a range, so no key both moves
  the value and scrolls.
- **Pointer.** `DragMode::Range` holds the range, its content box's page x and the value
  before the press. The release sends `change`, then the click (a range's drag is the one
  drag that ends with a click, as in Chromium).
- **Host.** `bind:value` listens to `input` (its data is the new value); `value_of` (the
  `expect-value` step, `blur` data) gives the sanitized value. AT-SPI `SetCurrentValue` on a
  range with no `aria-valuenow` sets its value (Blitz's `set_range_value`) and sends `input` and
  `change`; Increment and Decrement press ArrowRight and ArrowLeft as before. A value the app
  refuses (an `input` handler that keeps the model) stays shown, as in a browser; JF1d's
  write-back after a refused edit is for text fields.
- **Limits.** No vertical range (`writing-mode`), no `list` tick marks, no pointer capture, the
  focus ring also after a click (as every Blitz input: `:focus-visible` never matches).

Tests: `tests/parity/specs/range.scm` on `tests/parity/range/app.roc` (web and Blitz, the same
verdict); blitz-tests `range_input` and blitz-dom `range::tests`; the range of the `keys` check
of blitz-a11y (AT-SPI slider, Value interface, `SetCurrentValue`); Blitz mutants of 0063 and app
mutants in `scripts/spec-parity-mutants.txt`.

### DF1: `<select>` (2026-12-03)

Blitz patch 0065 (`blitz-dom/src/select.rs`; the box in `layout/construct.rs` and
`layout/inline/build.rs`; the keys in `events/mod.rs`, the press in `events/pointer.rs`;
`draw_select` in `blitz-paint`; `ShellProvider::open_select` in `blitz-traits`), and the host's
list (`platforms/blitz/host/src/select.rs`: placement, keys, pointer, typeahead, the AT-SPI
Expand and Collapse actions, the `select-option` spec step). HTML gives the selectedness rules;
Chromium 156 on Linux (measured in the sandbox, `.tmp/probe` of the work tree) is the reference
for the keys, the events, the list and the size. The design (`.tmp/design/dfc.md` section 3)
differed from Chromium where the table says so; Chromium won.

| Rule | Chromium | Blitz before | Blitz with 0065 and the host's list |
|---|---|---|---|
| no option `selected` | the first option that is not disabled | no box, no value | the same as Chromium |
| two `selected` | the last | | the same |
| `value` set, no option has it | `selectedIndex` -1, value `""`, an empty box | | the same |
| `value` set before the options come | the first option (the value is lost) | | the option the `value` attribute names, when it comes: the model's value is the `value` attribute (the engine's `Op::Prop`), read again at each change of the options (JF1, 4a's Q5) |
| the option of the value removed, then back | the first option, then it stays | | `""` while it is gone, then the option again (the `value` attribute still names it) |
| an option's value | its `value`, else its text stripped and collapsed (`" b  x "` is `b x`) | | the same |
| an option's label | its `label` when not empty, else its text | | the same |
| disabled options, a disabled `optgroup` | not chosen by keys or the list; a `value` that names one selects it | | the same |
| the box | 13.333 px Arial, 1 px `#767676` border, 3 px radius, white, inline-block; as wide as the widest option and the arrow (an option of one `a`: 30 px; a group's label does not count); empty 22 x 19 px; disabled grey | nothing painted, no box | the same rules (the font is the app's, so the widths follow it) |
| ArrowDown, ArrowRight / ArrowUp, ArrowLeft (closed) | the next / previous option that is not disabled; nothing at an end; `input`, then `change` | nothing (KB4 kept the keys) | the same as Chromium |
| Page Down, Page Up (closed) | three rows on (`NextValidIndex`, skip 3) | nothing | the same |
| Home, End (closed) | the first, the last option that is not disabled | nothing | the same |
| with Ctrl, Shift or Meta | nothing | | the same |
| no option selected | ArrowDown the first, ArrowUp nothing | | the same |
| letters (closed) | typeahead: the next option whose label starts with them; the same letter again goes on through those options; a word typed within 1 s; case-insensitive; Space in a word is a letter | nothing | the same |
| Space, Enter, Alt+ArrowDown, Alt+ArrowUp, F4 (closed) | open the list (the design: no Enter; Chromium on Linux opens) | nothing | the same as Chromium |
| a press (main button) | the focus, then the list | the focus | the same |
| a disabled select | no focus, no key, no list | | the same |
| keys in the open list | arrows, Page Up and Down (a page), Home, End, letters move the highlight; Space and F4 do nothing; no key reaches the page | | the same |
| Enter in the list | chooses the highlighted row (`input`, `change`; then a `click` at the select) | | the same, with no `click` |
| Tab in the list | chooses the highlighted row; the focus stays on the select (the design: Tab moves on) | | the same as Chromium |
| Escape, Alt+arrow, a press or wheel outside, a resize, the focus moved by code | close; after a key moved the highlight, they choose that row (the design: no change) | | the same as Chromium |
| the pointer over a row | highlights it; a close does not choose a row only the pointer highlighted (headless Chromium cannot show it: assumed) | | highlights it; not chosen at a close |
| a press outside | closes, and the page gets it (`mousedown`, the focus, `click`) | | the same |
| the options change while open | the list stays open with the new rows | | the same |
| the select removed while open | the list closes | | the same |
| the list near the window's edge | (headless Chromium draws no list) | | below the box, else above it with more room there, clamped to the window, moved left to end in it |
| accessibility | combo box, value, expanded; open: a list box of options, the highlighted one selected | nothing | combo box with its value and expanded state, Expand and Collapse; open: the host's list box and options (`aria-selected`) |

- **Value.** As 0063's range, the user's choice is in the element
  (`SpecialElementData::SelectChoice`), not in an attribute: the render law compares the
  attributes with the static render, and a write of the `value` attribute (the engine's
  `Op::Prop`) or of an option's `selected` takes the choice's place. The mutator syncs a select
  at its flush when its value, its options or their attributes change, so `:checked` matches the
  selected option.
- **Box.** A select is an inline root whose text is its selected option's label (its options
  have no box); `TextLayout::control_width` keeps the width of its widest option and the arrow
  (`SELECT_ARROW_SPACE`, 16 px). `draw_select` paints the chevron.
- **Top layer.** 0064's top layer held modal dialogs; 0065 adds popovers to it
  (`show_popover`, `hide_popover`): `modal_blocker` is the topmost modal entry, a popover above
  it is not inert (`is_above_modal_blocker`), and the hit test and the paint pass take it with no
  backdrop. These are the four small edits to 0064's functions.
- **Host.** `router.rs` `value_of` gives the selected option's value (`expect-value`, `blur`
  data). `select.rs` opens the list after the event that asked for it (`open_requested`, at the
  end of `ui::deliver`), takes events before Blitz (`intercept`), and follows the select after
  each pass (`refresh`). `<select multiple>` and `size` over 1 get the same list, and the first
  one of a run is one line on standard error.
- **Limits.** `multiple` and `size` over 1 are drawn as a drop-down list of one choice; no
  `click` after a choice; the list has its own look (the select's font, black on white, a blue
  highlight), not the system's; `required` is not checked on a select; the AT-SPI adapter of
  AccessKit 0.21 does not give a combo box's text value to AT-SPI (the value is in the AccessKit
  tree; over AT-SPI the open list shows it).
- **Origin.** One rule here is not Chromium's: a select's `value` (the engine's write) selects
  the option it names when that option comes after it, and again at each change of the options;
  and, as for the other fields, a handler that refuses a choice gets the model's option shown
  again. These are the rules of Joy's `runtime.js` (`restoreControl` and `pinOptions`, run after
  a build or a paint that changes a select's options, and after an event), which JF1 took from
  the Joy comparison (`docs/BOINK_COMPARISONS.md`); the code here is new. Joy is under the
  Apache License 2.0: see `THIRD_PARTY_NOTICES.md` and `licenses/joy/README.md`.

Tests: `tests/parity/specs/select.scm` on `tests/parity/select/app.roc` (web and Blitz, the same
verdict), `tests/blitz/select/mount.scm` (the mount orders, the JFP probe's select; Blitz only
until 4a's JF1 web half); blitz-tests `select_element` (15) and blitz-dom `select::tests`; the
select of the `keys` check of blitz-a11y; the host's `select::tests` (placement); host mutants
and Blitz mutants of 0065. The release host library grows by 115,176 B (dist, no debug info:
55,093,792 to 55,208,968 B).

### WL1: the window steps on Wayland (2026-12-03)

`blitz-window`, `blitz-windows` and `blitz-dev-window` ran on X11 only (Xvfb). Three ci steps
run the same checks on Wayland: `blitz-window-wayland`, `blitz-windows-wayland` and
`blitz-dev-window-wayland` (`scripts/ci.sh` window_step, `scripts/hidden-display.sh --wayland`).
That covers the todos window, the theme, links, opener, GPU failure, animation, frame and guard
windows; three OS windows with their titles and sizes; and the dev loop, level 3 and level 2
in real windows. The sandbox has weston and no X server, with no DISPLAY and no
`/tmp/.X11-unix` socket. Its network namespace is private, so no abstract X socket can be
reached either.

- **The windowing system.** The host's line `[host] window K: opened "T" WxH (logical WxH) on
  wayland` names it from the window's raw handle (`wayland`, `x11`, `appkit`, `win32`). Each
  window subcommand of `scripts/blitz.sh` (window, windows, dev --window, wayland) ends with a
  tally of the `opened` lines that its logs keep (`blitz: windows opened: 18 on wayland`). With
  `BLITZ_WINDOW_SYSTEM`, which ci sets to `x11` or `wayland` per step, a window on another
  system fails the step, and so does a step that left no `opened` line. A window that cannot
  reach the compositor therefore cannot pass by falling back to X11. In the sandbox there is no
  X server to fall back to, and if there were one, the tally would fail the step.
- **The control.** With `HIDDEN_DISPLAY_NO_SOCKET=1` (test-only), `hidden-display.sh` takes
  weston's socket away once weston is ready, so WAYLAND_DISPLAY names no socket. Each Wayland
  step then fails, at its first window ("no event loop").
- **The compositor.** weston now runs desktop-shell instead of kiosk-shell. kiosk-shell made
  every toplevel fullscreen (1920x1080), so the size checks of `windows` and the dev state could
  not pass. desktop-shell runs with no panel, no lock and no animations, and each window gets
  the size it asks for, as on a desktop.
- **The title.** On Wayland `windows` also runs with `WAYLAND_DEBUG=1` and checks that the
  compositor got each of the three titles (`xdg_toplevel.set_title`).
- **The GPU failure line.** `tests/blitz/gpu/fail_layer.c` now also hooks
  `vkCreateWaylandSurfaceKHR`. Its `swapchain:N` now fails the swapchains of the surfaces made
  after the first N, where it used to fail the calls after the first N. On Wayland a window
  makes its swapchain a second time at its first configure, so counting calls hit the first
  window's resize instead of a later window. The line comes for the first and for a later
  window on both systems.
- **Limits on Wayland.** Two checks cannot run in weston's headless backend. The step says so in
  a `limit on Wayland` line, and its pass note lists them:
  - Enter on a link (LK1): that backend has no keyboard, and Wayland lets no client send keys
    to another client's window (X11 has XTEST).
  - A window closed while openers run (OP3): only the compositor sends a window its close
    (`xdg_toplevel.close`), and that backend has no pointer to press a close button with.

  Both run on X11 in `blitz-window`. They are limits of the test environment, not skips. A
  skip, a part that did not run here for want of a tool, is named in a window step's pass note
  as `skipped (not passed): ...`, and with `RELEASE_GATE=1` it fails the step (HD2).
  `blitz-a11y` on Wayland comes after 0.0.1.
- **Finding.** A swapchain that fails when a window is resized panics in wgpu's
  `Surface::configure` (exit 134), where it should end with the "no usable GPU" line.
  anyrender's `set_size` has no error path; patch 0003 covers only the resume. It showed up
  on Wayland when the layer still counted calls (`FAIL=swapchain:1`): the first window's
  second swapchain, made at its first configure, failed, and the app panicked. That was under
  both kiosk-shell and desktop-shell. It can happen on either system when a resize meets a lost
  surface. It is not fixed here.
