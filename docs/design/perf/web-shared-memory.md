# Web shared memory: an opt-in wasm threads build

Status: design, not built. Date: 2026-12-26. User decision of the perf-010 review, section 5: "Plan an opt-in SharedArrayBuffer / wasm threads build now". Findings P26 and P29 of the review, section 8.6 of `docs/design/perf/worker-fork-join.md` (W11).

Trees and marks:

| Mark | Tree |
| --- | --- |
| B | roc-boink, branch perf-dsab (base 79d2f244). Paths with no mark are in B. |
| W | `B/platforms/web/www` |
| FJ | `docs/design/perf/worker-fork-join.md` (the W11 design) |
| Zstd | the Zig 0.17.0 standard library of `tools/zig/lib/std` |

Line numbers are from these commits. Check them again before an edit. W11 changes `W/jobs.js` and `platforms/web/host/host.zig` before this work starts.

## 1. Decisions in short

| Topic | Decision |
| --- | --- |
| Opt-in | A site gets the threads build only when the app author asks for it (`boink build --web-threads`). The default site stays as it is: one plain wasm, no new headers, no new JS. |
| Selection at run time | `boot.js` loads the threads wasm only when `crossOriginIsolated` is true and a shared `WebAssembly.Memory` can be made. Else it loads the plain wasm and the message path of W11 (FJ section 8). Both wasm files are in the site. |
| Roc API | No change. `core.Worker`, `Frame`, `Gpu` and the fork API of FJ section 4 stay as they are. Roc code cannot see which build runs. |
| Memory | One shared `WebAssembly.Memory` for the page instance, the render Worker, every service Worker and every pool lane. Each instance has its own stack and TLS block in that memory. |
| Toolchain | Zig 0.17 can build the host for wasm threads today (checked, section 4.1). The pinned Roc (nightly 2026-12-16) cannot: its app object forbids shared memory and `roc build` has no flag for the link options (section 4.2). The threads build is blocked on upstream Roc (U1 to U3). |
| Refcounts | Not atomic. The ownership rules of FJ 5.3 hold in one shared memory too: a Roc value is reachable from one instance at a time, or it is static (refcount 0). No upstream change for refcounts. |
| Allocator | `hostlib/alloc.zig` gets a lock (stage A), then per-instance page caches (stage B). The main thread never waits on a futex: it spins for a short time only. |
| Copies | A fork chunk and its result: 0 copies (4 on the message path). A service answer: 1 copy (about 4 each way today). A readback: 1 copy (3 to 4 today). The command list to the render Worker: 0 copies. |
| P26 | Stage R: WebGPU, the replay of command lists and readbacks move to a render Worker with an `OffscreenCanvas`; the game step stays on the page thread. Stage G (the game step in a Worker under a model lock) is recorded, not planned, until measurements show the step is the cost. |
| Cancel | A Worker that runs in shared memory is never terminated while it holds a host lock. A stop that cannot be safe ends the app instance and restarts it (as a trap does today). |
| Dependencies | W11 (fork and join, kept lane instances, `MessageChannel` lanes) lands first. This work replaces its transport, not its model. |

## 2. What exists today

### 2.1 Web host and JS

| Fact | Where | Effect for a threads build |
| --- | --- | --- |
| No `SharedArrayBuffer`, no `Atomics`, no `OffscreenCanvas` in W | grep; FJ:79 | Everything in this document is new. |
| The dev server sends no COOP or COEP header, by design | `zig/boink/src/devserve.zig:18-19`; `docs/GUIDE.md:2904` | `boink dev` needs a threads mode that adds them (section 12.4). |
| There is no `boink preview` command | grep of `zig/boink/src`, `docs` | Open question Q4. |
| A site has one `app.<hash>.wasm` and a stable `_boink/boot.js` that calls `mount` | `zig/boink/src/site.zig:7, 198, 251, 465` | A threads site has a second wasm, and `boot.js` picks one. |
| The host configs of a site (`_headers`, `.htaccess`, nginx, Caddy, Vercel, Firebase, Azure) set only caching and rewrites | `zig/boink/src/hosts.zig:1-20, 220-284, 410-416, 499` | The threads build adds the COOP and COEP lines to each. |
| The web host object: `wasm32-freestanding`, features `simd128` added, `ReleaseSmall`, `pic` | `build.zig:107-111, 113-116, 141-157` | A second host object with `atomics` and `bulk_memory` (section 4.1). |
| `roc build` flags of a web app: `--target=wasm32 --wasm-stack-size=1048576`, no memory flags | `scripts/roc-build-app.sh:77`; `zig/boink/src/main.zig:1255-1260`; `zig/boink/src/dev.zig:184` | No way to ask roc for shared memory (section 4.2). |
| Platform flavors: check, `release`, `release,nosets`, `dev` | `zig/boink/src/flavor.zig:74-77` | A `threads` axis (section 12.2). |
| One app instance per page; a trap ends it and a fresh instance mounts | `W/runtime.js:335-394` (`restartable`), `W/runtime.js:396-398` (`boot`) | A restart in threads mode also makes a new `Memory` and new Workers. |
| Every call into the instance goes through `guarded` | `W/runtime.js:2855-2866` | The one place to add a lock check in stage G. |
| Text out of wasm memory: `TextDecoder.decode` on a view of `x.memory.buffer` | for example `W/runtime.js:934`, `W/game.js:525` | A view of a shared buffer must be copied first (section 11). |
| JSPI tasks on the page thread | `W/runtime.js:292, 2304` | Stay on the page thread. JSPI works on shared memory. |
| Jobs: a fresh instance per job; a service: one Worker with a kept instance | `W/jobs.js:29-116` | Replaced by lanes and services on the shared memory. |
| Pool size `min(4, cores - 1)` | `W/jobs.js:130` | User decision: cores - 1, at most 16 (also on the W11 path). |
| A timeout or a cancel terminates the Worker | `W/jobs.js:144, 226` | Not safe with shared memory while the Worker holds a lock (section 10). |
| The frame loop: step, route, check, encode, submit and the DOM refresh in one rAF callback | `W/game.js:520-646` | P26. |
| The command list is a view of wasm memory, replayed in the same turn; a list that waits for the device is copied | `W/game.js:582, 593` | The render Worker reads it in place (section 9.6). |
| A readback: `getMappedRange(...).slice()`, then `listOf` and `put` into wasm | `W/game.js:371`, `W/game.js:555-576` | 1 copy into shared memory in place of 3 (section 9.5). |
| `writeBuffer` from a view of wasm memory | `W/game.js:397` | Needs `AllowSharedBufferSource` (section 11). |

### 2.2 Host Zig code that assumes one thread

| Fact | Where |
| --- | --- |
| The allocator state is plain globals: `DIR`, the run lists, `POOL_LO`, `POOL_HI`, the caches | `hostlib/alloc.zig:92-146, 372-435` |
| A grow moves the segment tables to the new top (a copy and a change of `DIR`) | `hostlib/alloc.zig:276-320` (`poolGrow`) |
| Memory grown by other code (Roc's boxy runtime) is marked foreign | `hostlib/alloc.zig:284-286, 313` |
| Check-build counters `LIVE_BYTES`, `ROC_BYTES`, `ROC_ALLOCS` | `hostlib/alloc.zig:639-648` |
| The stack canary: `CANARY_BASE` and `STACK_LIMIT` are globals; the floor is "top of stack minus `STACK_SIZE`" | `hostlib/canary.zig:7-25` |
| The crash log `LOG` and `LOG_CRASH` | `hostlib/roc.zig:14, 47` |
| Entry out buffers: `JOB_OUT`, `SERVICE_OUT`, `SERVICE_LAST` | `platforms/web/host/host.zig:464-500` |
| Game state: `GAME_CMDS`, `GAME_OUT`, `E.MODEL` | `platforms/web/host/host.zig:510-534, 446-451` |
| 54 globals in `host.zig`, 86 in `hostlib/engine/*.zig` | grep `^var\|^pub var` |
| The host glue of the ABI already uses `@atomicRmw` for refcounts (plain ops today, real atomics once the `atomics` feature is on) | `platforms/web/host/roc_platform_abi.zig:138-139, 202-204, 350-351, 364-365` |

In a shared memory every global of the data segment is shared by all instances. Only wasm globals (`__stack_pointer`, `__tls_base`) are per instance.

## 3. Goals, rules, non-goals

| Kind | Item |
| --- | --- |
| Goal | 0 copies for fork chunks and results between the service and the lanes, as on native. |
| Goal | No page-thread trip for a chunk, a job answer or a lane wake. |
| Goal | WebGPU work (check, encode, submit, map) off the page thread (P26, stage R). |
| Goal | The same bits as the plain build and as native (FJ 4.3, D1 to D5). |
| Rule | The Roc API does not change. |
| Rule | The plain build does not change in size or behaviour. All threads code is in a new add-on and a second host object. |
| Rule | The page thread never blocks on a futex (`memory.atomic.wait32` traps there). It may spin for a bounded time. |
| Rule | A site without isolation headers works as today, with no error. |
| Non-goal | A service Worker shim that adds COOP and COEP (it reloads the page and breaks embeds). Open question Q3. |
| Non-goal | Stage G (game step in a Worker) in this plan. |
| Non-goal | Atomic Roc refcounts. |
| Non-goal | `wasm64` or memory above 4 GiB. |

## 4. Toolchain

### 4.1 Zig 0.17: works today

Checked on 2026-12-26 with `tools/zig/zig` 0.17.0 (a small test file with a `threadlocal`, an `@atomicRmw` and a `@memcpy`):

| Build | Result |
| --- | --- |
| `build-obj -target wasm32-freestanding -mcpu=lime1+simd128` (as the host today) | Features `... +simd128 -shared-mem`. The `-shared-mem` mark makes `wasm-ld --shared-memory` fail. The current `platforms/web/targets/wasm32/host.wasm` has the same mark. |
| `build-obj ... -mcpu=lime1+atomics+bulk_memory+simd128 -fno-single-threaded` | Features `+atomics +bulk-memory +bulk-memory-opt ... +simd128`, no `-shared-mem`. |
| `build-exe ... --import-memory --shared-memory --max-memory=1073741824 -fno-entry` | Links. The memory import `env.memory` has flags 3 (maximum and shared). |
| `build-exe` with `--shared-memory` and no `atomics` | Error: "shared memory requires atomics and bulk_memory CPU features". |

What Zstd gives:

| Part | Where |
| --- | --- |
| Futex wait and wake with `memory.atomic.wait32` and `memory.atomic.notify` | `Zstd/Io/Threaded.zig:960-969, 1118-1122`; `Zstd/Thread.zig:893` |
| Per-thread stack and TLS set-up: `__set_stack_pointer`, `__wasm_init_tls` | `Zstd/Thread.zig:1017-1020, 1100` |
| `atomics` and `bulk_memory` CPU features | `Zstd/Target/wasm.zig:8-9, 38-50` |
| Build options `import_memory`, `max_memory`, `shared_memory` | `Zstd/Build/Step/Compile.zig:40, 50-51` |

The host does not use `std.Thread.spawn` (that is WASI threads). JS makes the Workers. The host only needs: the features, `threadlocal`, atomics, the futex builtins, and a small `thread_init` export that copies what `Zstd/Thread.zig:1017-1020` does.

### 4.2 Roc nightly 2026-12-16: blocked

Checked on 2026-12-26 with `tools/roc/roc` (`nightly-2026-12-16-0107675`). The app object was copied out of roc's temp directory during a build of `examples/counter_l3`.

| Fact | Evidence | Effect |
| --- | --- | --- |
| roc compiles the app with LLVM for `wasm32-unknown-unknown` and links with its built-in `wasm-ld` (LLVM 22.1.8) | strings in the roc binary; `wasm-ld:` lines in roc's output | The link is inside roc. boink cannot add linker options. |
| The app object has features `+bulk-memory-opt +call-indirect-overlong +extended-const +multivalue +mutable-globals +nontrapping-fptoint +sign-ext +simd128 -shared-mem` | target_features section of the app object | `wasm-ld --shared-memory` fails. Checked: "--shared-memory is disallowed by app1.o because it was not compiled with 'atomics' or 'bulk-memory' features." |
| The second object (compiler-rt) has no `-shared-mem` | same | Not a blocker. |
| `roc build` has `--wasm-memory` and `--wasm-stack-size` only | `roc build --help` | No flag for `--shared-memory`, `--import-memory`, `--max-memory` or for target features. |
| The final app wasm defines its memory (flags 1: a maximum, not shared) and exports it | wasm sections of a built app | The threads build must import the memory, so all instances use one `Memory`. |
| The app code calls `roc_llvm_rc_decref_N_single_thread` and `..._single_thread` builtins; the builtins also have variants without the suffix | strings of the app object and the roc binary | Refcounts in app code are plain loads and stores. This is what section 8 needs. |
| The `-shared-mem` mark means LLVM lowered atomics or thread-locals of the builtins to plain code | LLVM wasm back end behaviour | If a builtin has a `threadlocal`, it becomes one global shared by all instances. Upstream must say (U4). |

### 4.3 Upstream asks (roc-lang/roc)

| Id | Ask | Why | Blocker for |
| --- | --- | --- | --- |
| U1 | A wasm threads mode: `roc build --target=wasm32 --wasm-threads` (or a platform header key in `targets.wasm32`), which compiles the app and the builtins with `+atomics,+bulk-memory` | Removes `-shared-mem` from the app object. | All of the threads build |
| U2 | In that mode, link with `--shared-memory --import-memory --max-memory=<n>` (n from `--wasm-max-memory=<bytes>`, a multiple of 65536), and keep the TLS symbols (`__tls_size`, `__tls_align`, `__wasm_init_tls`) | One `Memory` for all instances; per-instance TLS for the host. | All of the threads build |
| U3 | Keep the app's refcounts single-thread in that mode (no atomic RMW per incref), or give a switch | Speed; section 8 makes atomics unneeded. | Speed only |
| U4 | A list of the builtins' mutable globals and thread-locals (for example `native_callable_caller_cell`, the hot-reload cells seen in the binary) and which of them a wasm app touches in `--opt=speed` and `--opt=size` | A global that more than one instance writes is a race. | Correctness check of step 0 |
| U5 | Say whether the specialized lowering (`--specialize=yes`, `scripts/roc-env.sh`) ever calls `memory.grow` itself (the allocator expects only the boxy runtime to do that, `hostlib/alloc.zig:284`) | A grow outside the allocator lock. | Stage A lock |

Each upstream change needs a Roc pin bump, with the checks of the pin rule (memory "Roc pin 12-16"). The threads build cannot ship on nightly 12-16.

### 4.4 A path with no upstream change (not recommended)

boink could rewrite roc's final wasm: import the memory as shared with a maximum, make the data segments passive with a one-time init behind an atomic flag, and export a setter of `__stack_pointer`. The host would use a per-instance slot global in place of `threadlocal` (no TLS without `--shared-memory` at link time).

| For | Against |
| --- | --- |
| No wait for upstream. | A wasm rewriter in boink: new, large, and it must follow every roc linker change. |
| | U4 is still needed: the stripped builtin atomics and thread-locals are plain code, and nothing tells which globals are shared. |
| | The `-shared-mem` mark exists to stop exactly this. |

Open question Q1.

## 5. Memory model

### 5.1 Instances

| Instance | Thread | Made by | Runs |
| --- | --- | --- | --- |
| I0, page | Page main thread | `boot` (`W/runtime.js:396-398`), first | `start`, the view, handlers, tasks (JSPI), `frame`. Owns the game state. Makes the `Memory`. |
| IR, render | Render Worker (stage R) | `game.js` | No Roc. JS only, but reads and writes shared memory: command lists, the readback ring. It has no wasm instance. |
| IS1..ISm, services | One Worker per service (as today) | `jobs.js` | `service`, `join`, and chunks of its own fork (help, FJ 5.1 step 4). |
| IL1..ILk, lanes | Pool Workers, k = clamp(cores - 1, 1, 16) | `jobs.js` | 140 jobs and fork chunks, pulled from the shared queue. |

All wasm instances come from one `WebAssembly.Module` (the threads wasm) and import the one `Memory`. The module and the memory are sent to each Worker with `postMessage` (both can be cloned to a Worker of the same agent cluster when the page is cross-origin isolated). Table indices are the same in every instance of one module, so a `Box(Run)` or a `Lane` box made in one instance can be called in another (`docs/design/gpu-worker-design.md:106`). The design does not need this, but it is safe.

### 5.2 Layout

| Region | Owner | Note |
| --- | --- | --- |
| Data segments | Shared | Written once by `__wasm_init_memory` of the first instance (wasm-ld makes the segments passive and guards the init with an atomic flag). Later instances skip it. |
| I0 stack | I0 | The linker stack of `--wasm-stack-size=1048576` (`hostlib/canary.zig:7`). |
| Heap | Shared | `hostlib/alloc.zig`, section 7. |
| Stack and TLS of each other instance | That instance | Allocated from the heap by `thread_init` (5.3). 1 MiB stack plus `__tls_size`. 16 lanes and 4 services: 20 MiB. |
| Fork records, ticket queue, rings | Shared, host owned | Section 9. |

### 5.3 Start of an instance that is not I0

| # | Who | Step |
| --- | --- | --- |
| 1 | Worker JS | `WebAssembly.instantiate(module, { env: { memory, ... } })`. The start function sees the init flag set and returns. |
| 2 | Worker JS | `x.thread_init(role)`. No other export before it. |
| 3 | Host (new export) | Allocate the stack and the TLS block (alloc lock); `global.set __stack_pointer` (as `Zstd/Thread.zig:1100`); `__wasm_init_tls(block)` (as `Zstd/Thread.zig:1020`); set the threadlocal `ROLE` and `CAN_WAIT = true`; write the stack canary for the new stack. Return the instance id. |
| 4 | Worker JS | Lanes enter `lane_loop()` (9.2). Services wait for messages. |
| 5 | On a lane or service end | `thread_exit()`: free the stack and the TLS block, after the stack pointer is set back to a small static stack. |

I0 sets `CAN_WAIT = false` in `start`.

### 5.4 The maximum of the memory

A shared memory must have a maximum. The module declares `--wasm-max-memory` (proposed default 1 GiB, flag `--web-threads-max-mb`). JS may give a `Memory` with a smaller maximum: an import matches when its maximum is not larger than the declared one. So `boot.js` tries 1 GiB, then 512 MiB, then 256 MiB, and falls back to the plain wasm if all fail (mobile browsers can refuse a large reservation). The allocator reads the real maximum at start.

## 6. Host state per instance

Every global of the host is one of three kinds. A check build asserts the kind on each export.

| Kind | Rule | Members |
| --- | --- | --- |
| Main only | Touched only by I0. Stays a plain global. A check build traps when `ROLE != main`. | `E.MODEL` and the engine (`hostlib/engine`), tasks, replies, effects, `GAME_*`, keep, law, render (`host.zig:398-1567` except the rows below) |
| Per instance | `threadlocal` | `JOB_OUT`, `SERVICE_OUT`, `SERVICE_LAST` (`host.zig:464-500`); `CANARY_BASE`, `STACK_LIMIT` (`canary.zig:11-12`); `LOG_CRASH` (`roc.zig:47`); the alloc counters (`alloc.zig:639-648`, summed over instances when read, as P17 on DVUI); the lane context table (FJ 5.2) |
| Shared | Atomics or the alloc lock | The allocator (section 7); the ticket queue and fork records (9.2); `LOG` (`roc.zig:14`): a lock, or one log per instance read by the crashing Worker |

`writeStackCanary` (`canary.zig:14-25`) finds the floor as "the probe address minus `STACK_SIZE`". That stays right for a heap stack of exactly `STACK_SIZE` bytes, if `thread_init` calls it from the new stack.

## 7. Allocator (`hostlib/alloc.zig`)

### 7.1 Stage A: one lock

| Item | Detail |
| --- | --- |
| Lock | One word in the data segment. `roc_alloc`, `roc_dealloc`, `roc_realloc`, `js_alloc` and the host calls (`alloc.zig:708-806`) take it. |
| Wait | A Worker (`CAN_WAIT`): spin 64 times, then `memory.atomic.wait32`. I0: spin only, for at most 1 ms, then trap with "alloc lock held" (a lane that holds the lock for 1 ms is a bug). |
| Wake | The unlock does `memory.atomic.notify(1)` only when a waiter count is not 0. |
| Grow | Under the lock. `memory.grow` is atomic in wasm, so a grow by another instance is seen by `memory.size` at once. |
| Foreign grow | U5. If roc can grow memory itself, `poolGrow` (`alloc.zig:281`) already treats it as foreign; under the lock that stays right. |

### 7.2 Stage B: caches, no moving tables

| Item | Detail |
| --- | --- |
| Fixed tables | The maximum is known at start (5.4). The segment tables for the whole maximum get fixed places, or `DIR` entries never change once set. Then a reader of the unit table needs no lock: `poolGrow`'s move of tables (`alloc.zig:276-320`) is not done in threads mode. |
| Page caches | Each instance keeps, per small class, one current page (threadlocal). An alloc from it takes no lock. A page is taken from and given back to the global lists under the lock. |
| Remote free | A free of a block in a page that another instance holds goes onto that page's remote list with an atomic push. The owner takes the list at its next alloc in that class. The design follows mimalloc's thread-free list. |
| Large blocks | Under the lock, as stage A. Fork chunks and results are often large: one lock per chunk, not per element. |
| Main thread | Its small allocs are lock-free in stage B. Only large allocs spin. |

Stage A is enough for correct results. Stage B is for speed after measurements (section 16).

## 8. Refcounts and ownership

The app uses single-thread refcount code (4.2). It is safe because of these rules. They are the native rules of FJ 5.2 and 5.3.

| Id | Rule | Who keeps it |
| --- | --- | --- |
| O1 | A Roc value with a refcount not 0 is reachable from one instance at a time. | Host |
| O2 | A move from instance A to instance B is a host handover: A writes the pointer, then a release store (or a seq_cst RMW) on a word that B reads with an acquire load. After the handover A does not touch the value. | Host (ticket queue, fork record, rings) |
| O3 | Bytes that many instances read at once (`shared`, `consts`) are marked static (refcount 0) for the length of the fork, as on native (FJ 5.3, `roc_platform_abi.zig:138, 350`). The service sets the refcount back only after `left == 0`. | Host |
| O4 | A list that Roc code also keeps (refcount 2 or more) is copied once before it crosses (the service answer, FJ 5.3 last paragraph). | Host |
| O5 | A chunk that is a seamless slice or not unique is copied once (FJ 5.3). | Host |
| O6 | Closures (`Run`, `Lane`, `Join` boxes) are made, used and dropped in one instance (FJ 5.2). | Host |

Check build: with `block_header` (`build.zig:95-106`), each block records the instance id of its last owner. A handover sets it. `roc_dealloc` and `realloc` from another instance with no handover is a report ("cross-instance free"). A spec counts the reports: it must stay 0.

## 9. Data paths with 0 copies

### 9.1 Copy counts

| Path | Today (plain) | W11 message path (FJ 8.5) | Threads build |
| --- | --- | --- | --- |
| Fork chunk to a remote lane | n/a | 2 (slice, put) | 0 |
| Fork result back | n/a | 2 | 0 |
| Shared bytes of a fork | n/a | 1 per fork, 1 per lane | 0 (static mark) |
| Consts | n/a | 1 per stamp, 1 per lane | 0 (static mark, kept until the next stamp) |
| 140 job input | 2 (`named`, `put`, `W/jobs.js:48-60`) | 2 | 1 (the input bytes into a heap block by I0 or by `js_alloc` directly) |
| 140 job answer | 2 (slice, put) | 1 to 2 | 0 (handover of the answer list to I0) |
| Service answer (mail) | about 4 | 2 (FJ 9) | 1 (O4 copy in the service instance, then a handover) |
| Post from a frame list to a service | about 4 | 2 | 1 (the post bytes are inside the command list, which I0 reuses: copy into a block, then a handover) |
| Readback | 3 to 4 (`W/game.js:371`, `listOf`, `put`) | same | 1 (`getMappedRange` into the shared ring, in the render Worker) |
| Command list to the GPU | 0 (in the same turn), 1 when the device is late (`W/game.js:593`) | same | 0 (the render Worker reads it in place, 9.6) |
| Game state (`Box(Model)`) | 0, it never leaves I0 | same | 0, it never leaves I0 |

### 9.2 Ticket queue and fork record in shared memory

The native model of FJ 5.1 and FJ 6, in host Zig code that both hosts can share:

| Part | Detail |
| --- | --- |
| New file | `hostlib/jobs/forkcore.zig`: the ticket queue, the fork record (`n`, `next`, `left`, `results[n]`, `failed`), the lane context table. No threads, no fibers: atomics and a futex hook only. `hostlib/jobs/jobs.zig` (native) and the web host both use it. |
| Queue | A ring of tickets with a lock word (short holds). A push wakes one waiting lane with `memory.atomic.notify`. |
| Lane loop | Export `lane_loop()`: wait on the queue word (`memory.atomic.wait32`, the Worker may block), pull a ticket, run it, repeat. It returns to JS only when the lane must stop (`STOP` word) or must post to the page (a job answer is ready). |
| Fork | The service instance moves the chunks (O2), fills the record, pushes one ticket, helps (FJ 5.1 step 4), then waits on `left` with `memory.atomic.wait32`. The lane that makes `left` 0 notifies. |
| Job (140) | I0 pushes a job ticket (`pool_submit`, page thread: a short spin on the queue lock). The lane writes the answer list into the job slot and posts a small message (`{ done: id }`) to the page before it waits again. A Worker can post while it then blocks in wasm. No `Atomics.waitAsync` on the page. |
| Determinism | D1 to D5 of FJ 4.3 hold: slot `i` for chunk `i`; no lane count reaches Roc. |

The W11 `MessageChannel` lanes (FJ 8.1) are not used in threads mode. The page still starts the Workers and hands them the module and the memory once.

### 9.3 Services

A service keeps its own Worker and instance (as FJ 8.2). Its inbox is a ring in shared memory plus a `postMessage` wake from the page (the service Worker waits in its JS event loop, not in a futex, so it can also take `close`). Posts from a frame list: I0 copies the post bytes into a block and pushes it onto the inbox ring (O2). The answer: the service copies it once (O4) and pushes it onto the page's mail ring; then it posts `{ mail: port }` to the page. I0 builds `Frame.Raw.mail` from the ring blocks with no further copy.

### 9.4 Jobs that are cancelled or time out

See section 10.

### 9.5 Readbacks

The render Worker owns the slab ring (`W/game.js:317-335`). After `mapAsync` it copies `getMappedRange` into a block of a readback ring in shared memory (1 copy; a mapped range is its own `ArrayBuffer`, so this copy cannot go). It pushes the block and posts `{ arrived }` to the page. I0 hands the blocks to `Frame.Raw.readbacks` with no further copy.

### 9.6 The command list to the render Worker (stage R)

| Step | Who | Detail |
| --- | --- | --- |
| 1 | I0 | `frame(desc)` gives the list (`host.zig:510-534`). The host keeps the list of frame N in a ring of 3 slots, not in the one `GAME_CMDS`. |
| 2 | I0 | Writes (slot, ptr, len, frame) and a release store of `published = N`. Posts `{ frame: N }` to the render Worker. |
| 3 | Render | Checks and encodes from a `Uint8Array` on the shared buffer: 0 copies. `writeBuffer` reads the payloads in place. |
| 4 | Render | Release store of `done = N`. |
| 5 | I0 | Before it reuses slot `N mod 3`, it reads `done`. If `done < N - 2`, the turn is skipped (the frame waits, the page never blocks), and a `behind` report is raised. |

## 10. Cancel, crash and restart

| Event | Plain build (today) | Threads build |
| --- | --- | --- |
| 140 job timeout or cancel (`W/jobs.js:144`) | `terminate()` | Set the job's stop flag. The allocator checks a per-instance stop word at each alloc entry, where `canary.check()` already runs (`canary.zig:34-42`), and traps there before it takes the lock. A trap unwinds out of wasm; the lane frees its context and returns to `lane_loop`. The job's blocks leak until the app restarts (as native `stopThread`, FJ 5.4). |
| A job that does not allocate and runs past `CLOSE_NS` (1 s) | `terminate()` | The lane publishes `IN_LOCK` (alloc lock or queue lock held). If `IN_LOCK` is 0, the page terminates the Worker and starts a new lane; the lane's stack and TLS leak. If `IN_LOCK` is 1 for longer than 1 s, the shared memory is poisoned: the app restarts (KT6 path, `W/runtime.js:335-394`). |
| `close!` of a service (`W/jobs.js:226`) | `terminate()` | Stop flag, then the same two cases. Chunks of its fork in flight on lanes end; the lanes drop their results (the fork record is marked closed). |
| A trap in a lane or service | The Worker's instance is lost | The instance lives (a trap leaves no lock held, because locks are taken only after the stop check and released before any Roc call). The chunk is reported failed (FJ 5.5). |
| A trap in I0 | Restart with a fresh instance | Restart with a fresh `Memory`: all Workers are terminated (their memory is dropped anyway) and made again. |
| Out of memory (the maximum reached) | Trap | Trap in the instance that asked. If it is I0: restart. |

## 11. JS rules in threads mode

| Rule | Why |
| --- | --- |
| Take `memory.buffer` again before each view, always | For a shared memory, a grow by another instance does not detach the old `SharedArrayBuffer`; it keeps its old length. A view past it throws. The current code already takes views again after its own calls (`W/game.js:575-576`). |
| Copy before `TextDecoder.decode` (`text(p, n)` helper with `slice()`) | `TextDecoder.decode` rejects views of a `SharedArrayBuffer` in some browsers. Step 0 checks each browser of section 13. |
| `writeBuffer` and `writeTexture` from shared views | The WebGPU IDL takes `AllowSharedBufferSource`. Step 0 checks it in each browser; if one refuses, copy to a scratch `ArrayBuffer` in the render Worker (1 copy). |
| No `Atomics.wait` and no `memory.atomic.wait32` on the page thread | It throws or traps there. |
| Blob URL Workers | They get the page's COEP. The `worker-src blob:` rule of a CSP page stays (`W/jobs.js:25-26`). |
| `postMessage` of `Memory` and `Module` | Allowed only when cross-origin isolated. A failure here means: fall back. |

## 12. Build selection, headers, tools

### 12.1 `boink build`

| Item | Detail |
| --- | --- |
| Flag | `boink build --web-threads` (also a key in the app's site options, open question Q2). With no flag nothing changes. |
| Builds | Two roc builds of the app: the plain one (as today, `main.zig:1234-1263`) and the threads one (`--wasm-threads --wasm-max-memory=<n>`, U1 and U2) on the `threads` platform flavor. About twice the build time. |
| Site | `_boink/app.<hash>.wasm` and `_boink/app-mt.<hash>.wasm`; the add-on `_boink/threads.<hash>.js` (new, in `site.zig:50` `addon_names`). |
| Host configs | `hosts.zig` adds `Cross-Origin-Opener-Policy: same-origin`, `Cross-Origin-Embedder-Policy: require-corp` and `Cross-Origin-Resource-Policy: same-origin` to the shell URLs and `_boink/*` in `_headers`, `.htaccess`, `nginx.conf`, `Caddyfile`, `vercel.json`, `firebase.json`, `staticwebapp.config.json`. GitHub Pages cannot set headers: the summary line says the threads wasm will not load there. |
| Summary | One line: "threads build: needs COOP and COEP; without them the page uses the plain build". |

### 12.2 Platform flavor and host

| Item | Detail |
| --- | --- |
| Axis | `threads` in `zig/boink/src/flavor.zig:74-77`: rows `threads.roc` (check) and `threads-release.roc`. The axis edit points the `targets` of `platforms/web/main.roc` at `targets/threads/` and `targets/threads-release/`. |
| Host objects | `build.zig`: two more flavors of the loop at `build.zig:131-157` with `cpu_features_add` `atomics`, `bulk_memory`, `simd128`, `single_threaded = false`, and a build option `threads = true` that turns on `thread_init`, `lane_loop`, the locks and the `threadlocal` kinds of section 6. The plain objects do not change (the option is false, so the same code). |

### 12.3 `boot.js` at run time

```js
const mt = self.crossOriginIsolated === true && typeof SharedArrayBuffer === 'function';
// For each of 1 GiB, 512 MiB, 256 MiB: try new WebAssembly.Memory({ initial, maximum, shared: true }).
// On success: compile app-mt.wasm, mount with { memory, threads: true }. Any throw before the
// first Roc call: mount the plain wasm, as today.
```

The decision is made once, before the first Roc call. A page never switches builds after the app started. The plain wasm is fetched only on the fallback path.

### 12.4 `boink dev`, the test server, `boink preview`

| Tool | Change |
| --- | --- |
| `boink dev --web-threads` | `devserve.zig` adds the three headers to every answer, and builds the threads flavor. The comment at `devserve.zig:18-19` and `docs/GUIDE.md:2904` change. Without the flag: no change. |
| `W/serve.mjs` (examples and specs) | A `threads` word in the page URL (as `manual-time`, `nojspi`): the server adds the headers and serves the threads wasm. |
| `boink preview` | Does not exist. Q4: add it (serve `dist/` with the headers the host configs give), or document `boink dev --web-threads`. |

### 12.5 Size budgets

The plain site gets no new byte: all threads JS is in `threads.js`, loaded only on the threads path. `boot.js` gets about 10 lines for the choice; if that passes its budget, report it (rule: do not raise a budget). The threads wasm is a new file with a new budget, set with the user.

## 13. Browser support

Check every row again at step 0. The rows are from public release notes up to mid 2026 and are not measured here.

| Need | Chromium (desktop, Android) | Firefox | Safari (macOS, iOS) |
| --- | --- | --- | --- |
| Wasm threads, `SharedArrayBuffer` with COOP and COEP | Yes (Chrome 92 and later need isolation) | Yes (79 and later) | Yes (15.2 and later) |
| COEP `credentialless` | Yes (96 and later) | Yes (119 and later) | No (check) |
| `OffscreenCanvas` and `transferControlToOffscreen` | Yes | Yes (105 and later) | Yes (16.4 and later; WebGPU context: check) |
| WebGPU in a dedicated Worker | Yes (113 and later) | Where WebGPU is on (check per OS) | Where WebGPU is on (Safari 26; check) |
| JSPI (tasks, page thread only) | Yes (137 and later) | Check | No: apps with tasks do not start today either (`W/runtime.js:342-345`) |
| `TextDecoder` on a shared view | Check (copy anyway) | Check | Check |
| Large shared `maximum` on mobile | Can fail: retry smaller (5.4) | Can fail | Can fail |

Where a row is "no", the page falls back to the plain build. No browser loses a feature it has today.

## 14. Test plan

All browser tests run in headless Chromium with Playwright (`tools/playwright`, `scripts/browser-env.mjs`), as `tests/e2e/worker_web.mjs` and `service_web.mjs` do. The test server adds the isolation headers per run. No timing claims and no benchmarks.

| Id | Test | Pass when |
| --- | --- | --- |
| S1 | Selection: serve the threads site with headers | `crossOriginIsolated` is true, the threads wasm is fetched, the plain one is not. |
| S2 | Fallback: the same site with no headers; and with headers but `Memory` construction stubbed to throw | The plain wasm runs; the app works; no console error. |
| S3 | Same bits: tests/spec/service_fork (W11 F-tests) on the plain site, the threads site, and with 1 lane | Answer bytes are equal (FJ D1 to D5). |
| S4 | 0 copies: check-host counters for fork chunks, results, shared bytes (`fork_copies` of FJ 5.3, a new `sab_copies`) | 0 for unique chunks; 1 for the O4 and O5 cases; equal to the expected count per message. Extends the copy tests of review section 3 (T4 to T7). |
| S5 | Ownership: owner tags of section 8 on a fork-heavy spec | 0 "cross-instance free" reports. |
| S6 | Cancel: a 140 job that loops and allocates, with a 1 s timeout; one that loops and does not allocate | The first stops by the stop word, the lane lives on; the second is terminated (`IN_LOCK` 0); the pool works after both; heap checks pass (`checkTables`, `alloc.zig:879`). |
| S7 | Poison: a test hook holds the alloc lock in a lane and the job times out | The app restarts once, as after a trap; `app.restarts` is 1. |
| S8 | Grow: lanes allocate until memory grows several times while I0 runs frames | No `RangeError` from a view; all answers right. |
| S9 | Render Worker (stage R): `examples` GPU apps (Mandelbrot `Storage`, a `Target` game) and the GPU spec suite (`scripts/spec-web-gpu.sh`) on the threads site | Same pixels (existing golden checks) and same readback bytes as the plain site. P29: `Storage` still copies to the canvas texture in the Worker. |
| S10 | Behind: the render Worker is paused by a test hook | I0 skips turns after 2 frames, raises `behind`, never blocks; it goes on when the Worker resumes. |
| S11 | Restart: a trap in I0 on the threads site | A new `Memory`, new Workers, the app mounts; old Workers are gone. |
| S12 | Mutants of `threads.js` and the threads host (as `tests/jobs/mutants.py`): no handover fence, no static mark, no `done` check, wait on the page thread | Each mutant fails at least one of S3 to S10. |
| S13 | Firefox and WebKit runs of S1, S2, S3 (Playwright has both engines), not gating at first | Recorded; S2 must pass everywhere. |
| S14 | Host unit tests: `forkcore.zig` and the alloc lock under `zig test` with native threads | Same results as wasm; no deadlock with 1 lane. |

## 15. Implementation plan

Order: W11 first (all its steps 1 to 7, FJ 12). Then step 0 here. Steps 1 to 4 can be built and tested with the host parts only on a hand-linked test module, but the first end-to-end run of a Roc app needs U1 and U2.

| Step | Content | Files | Depends on | Blocked upstream | Agent |
| --- | --- | --- | --- | --- | --- |
| 0 | Spike and checks: a hand-linked threads module (Zig host plus a tiny C or Zig "app" in place of Roc) in Chromium, Firefox, WebKit; the browser rows of section 13; `TextDecoder` and `writeBuffer` on shared views; memory maximum retries. File the upstream issues U1 to U5. | `.tmp/dsab-spike/*` (not committed), this document (results) | none | No | Sonnet |
| 1 | Host threads option: second host objects, `thread_init`, `thread_exit`, `threadlocal` kinds, role checks | `build.zig`, `platforms/web/host/host.zig`, `hostlib/canary.zig`, `hostlib/roc.zig`, `hostlib/root.zig` | 0 | No (builds; no Roc app link yet) | Opus |
| 2 | Allocator stage A: lock, page-thread spin, stop word, `IN_LOCK`, per-instance counters | `hostlib/alloc.zig`, `tests/alloc/alloc_test.mjs` | 1 | No | Opus |
| 3 | `forkcore.zig`: queue, fork record, lane loop, futex hook; native `jobs.zig` moves onto it | `hostlib/jobs/forkcore.zig` (new), `hostlib/jobs/jobs.zig` | W11 step 3 | No | Opus |
| 4 | Web host exports on `forkcore`: `lane_loop`, `pool_submit`, rings for mail, posts, readbacks; command list slots | `platforms/web/host/host.zig` | 1, 2, 3 | No | Opus |
| 5 | Roc pin bump to a nightly with U1 and U2; `--wasm-threads` in roc calls | `scripts/roc-build-app.sh`, `zig/boink/src/main.zig`, `zig/boink/src/dev.zig`, `build.zig` | U1, U2 | Yes | Sonnet |
| 6 | Platform flavor `threads`; site build of two wasms; host configs; summary; `boot.js` choice | `zig/boink/src/flavor.zig`, `zig/boink/src/site.zig`, `zig/boink/src/hosts.zig`, `zig/boink/src/main.zig`, `platforms/web/main.roc` (targets only) | 5 | Yes (via 5) | Opus (many files) |
| 7 | `threads.js` add-on: memory, Workers, lanes, services, mail and readback rings, cancel and poison; `jobs.js` hands over to it in threads mode | `W/threads.js` (new), `W/jobs.js`, `W/runtime.js` (mount option `threads`, restart with a new memory) | 4, 6 | Yes (end to end) | Opus |
| 8 | Stage R render Worker: `OffscreenCanvas`, device and handle table in the Worker, command list slots, readback ring, GPU task kinds 136 to 138 through the Worker | `W/game.js`, `W/gpu.js`, `W/render.js`, `W/render-worker.js` (new) | 7 | Yes (end to end) | Opus |
| 9 | Dev and test servers: `boink dev --web-threads`, `serve.mjs` `threads` word; `boink preview` if Q4 says so | `zig/boink/src/devserve.zig`, `zig/boink/src/dev.zig`, `W/serve.mjs` | 6 | Yes (via 6) | Sonnet |
| 10 | Tests S1 to S14, mutants, a CI job with headers | `tests/e2e/threads_web.mjs` (new), `scripts/threads-web.sh` (new), `tests/jobs/mutants.py`, `scripts/ci.sh` | 7, 8, 9 | Yes | Sonnet (Opus for S4, S5 counters) |
| 11 | Allocator stage B (fixed tables, page caches, remote free) after measurements | `hostlib/alloc.zig` | 10, measurements | No | Opus |
| 12 | Docs and CHANGELOG: GUIDE section "Threads build", the comment of `devserve.zig`, FJ 8.6 points here | `docs/GUIDE.md`, `CHANGELOG.md`, `docs/design/perf/worker-fork-join.md` | each step | No | with each step |

Steps 1 to 4 and 11 need no upstream change. Steps 5 to 10 wait for U1 and U2 (or for Q1 to choose the rewrite path of 4.4).

The render Worker of step 8 could also run on the plain build with 1 copy of each command list (transfer). That is P26 option (a) without shared memory. It is not in this plan; open question Q5.

## 16. Risks

| Id | Risk | Level | Mitigation |
| --- | --- | --- | --- |
| R1 | Upstream Roc does not take U1 and U2, or takes them late | High | Step 0 files the issues with a small test. Steps 1 to 4 have value on their own (forkcore shared with native, a cleaner allocator). Q1 decides on the rewrite path. |
| R2 | A builtin global or thread-local of Roc is written by two instances (U4) | High | U4 audit; S3 with many lanes; S5 owner tags. |
| R3 | A host global used from a Worker that should be per instance | High | Role checks of section 6 in check builds; S3 to S8 run on the check host. |
| R4 | `terminate()` while a lock is held corrupts the heap | High | Section 10: stop word, `IN_LOCK`, poison and restart. S6, S7. |
| R5 | Page-thread spin on the alloc lock makes jank | Medium | Stage B makes page small allocs lock-free; lanes hold the lock briefly; the 1 ms trap shows bugs. |
| R6 | Isolation headers break cross-origin images, fonts, iframes and ads of a site | Medium | Opt-in only; the summary line says it; `credentialless` as an option where the browser has it (Q3). |
| R7 | Mobile browsers refuse a large shared maximum | Medium | Retry smaller (5.4), then fall back. |
| R8 | Browser rows of section 13 are wrong or change | Medium | Step 0 checks; S13; fallback on any throw before the first Roc call. |
| R9 | Two wasm files double the build time and the CI time of web sites with the flag | Low | Only with the flag. |
| R10 | The render Worker changes GPU error and lost-device reporting order | Medium | S9 and the GPU spec suite on both builds. |
| R11 | Memory use: one stack per instance, lanes that grow the shared heap never give it back | Low | 1 MiB per instance; the plain build's per-lane reset (FJ 8.3) has no match: the shared heap is one pool, so freed blocks are reused by all. |

## 17. Measure later

When benchmarks are allowed (no numbers now):

| What | Command | Expected direction |
| --- | --- | --- |
| Time of one forked physics step, plain W11 path vs threads build, 1 to 16 lanes | `scripts/bench.sh` with a threads site, `phys-worker` 1024 and 4096 bodies | Lower on the threads build; gap grows with chunk size. |
| Bytes copied per service message | S4 counters | 1 per answer and post on threads, about 4 on plain. |
| Page-thread time per frame with stage R | Chromium trace, Target game | Lower by the check, encode and submit time. |
| Alloc lock wait, stage A vs stage B | check host counter `alloc_spins` | Lower on stage B. |
| Memory per lane | `stats.heap` | Lower than the plain build with kept lane instances. |

## 18. Open questions for the user

| Id | Question | Proposal |
| --- | --- | --- |
| Q1 | If upstream Roc is slow on U1 and U2, build the post-link rewrite of 4.4 in boink? | No. Wait for upstream; do steps 1 to 4 meanwhile. |
| Q2 | Flag only (`boink build --web-threads`), or also a key in the app's site options so `boink dev` and CI pick it up? | Both: the key, with the flag to override. |
| Q3 | COEP `require-corp` only, or let the author pick `credentialless` (not in Safari)? Ship an optional `coi-serviceworker` style shim for hosts with no headers (GitHub Pages)? | `require-corp` default, `credentialless` as an option; no shim. |
| Q4 | Add a `boink preview` command (serve `dist/` with the headers of the host configs)? | Yes, small; it also helps plain sites. |
| Q5 | Do the render Worker (stage R) on the plain build too, with 1 copy of each command list? | Not now; measure stage R on threads first. |
| Q6 | Default `--web-threads-max-mb`: 1024? | 1024, retries to 256. |
| Q7 | Stage G (game step in a Worker under a model lock): keep it recorded only? | Yes, until measurements show the step is the cost. |
