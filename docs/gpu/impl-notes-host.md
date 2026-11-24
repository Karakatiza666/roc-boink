# Implementation notes: desktop host, phases 0 and 6

These notes record where the implementation differs from `DESIGN.md` or adds to it. They cover phase 0
(DVUI pin, headless frame) and the self-contained part of phase 6 (fibers, guard, canary, generic spawn ABI).

## Phase 0

- **Where packages go.** In Zig 0.17, `zig fetch --save` unpacks into the **project-local `zig-pkg/`**
  and keeps the tarball in `~/.cache/zig/p/`. `zig-pkg/` is now in `.gitignore`. Pin:
  `dvui-0.6.0-dev-AQFJmZgmBAGqbzc6FF8Y97w_IncZTfl3Z1mp13NdLWnb` (commit `9fa2a3f…`).
- **`.lazy = true` is added by hand.** `zig fetch --save` does not write it.
- **Optimize names.** In Zig 0.17 the modes are `debug`, `safe`, `fast` and `small`. Use
  `-Ddesktop-optimize=safe`; the default is `safe`, which is ReleaseSafe. The old names `ReleaseSafe` and
  `Debug` do not parse as option values.
- **The DVUI testing instance** also passes `.accesskit = .off`, as 9.1 asks ("accesskit off").
- **Gating.** Only the DVUI steps need `-Ddesktop`. Without it, `desktop-hello` fails with "desktop-hello
  needs DVUI: pass -Ddesktop". `desktop-test-fiber` does not use DVUI, so it runs without the flag.
- **How the exit check was run.** These ran with an empty `ZIG_GLOBAL_CACHE_DIR`, an empty
  `ZIG_LOCAL_PKG_DIR` and an empty `ZIG_LOCAL_CACHE_DIR` (all under `.tmp/nofetch/`), under
  `unshare -rn` (no network):
  - `zig build -l` (the configure phase, which is where Zig fetches packages) succeeded.
  - `zig build desktop-test-fiber` passed.
  - Nothing was fetched: `pkg/` stayed empty and the cache has no `p/`.

  I did not run a full `zig build test` this way. The other agent was using that step on its
  in-progress core changes. It runs the same `build()` configure as `-l`, and lazy packages are only
  fetched there.

## Phase 6

- **Files.**
  - `platforms/desktop/host/fiber.zig`: stacks, pool, `noinline switchTo`, naked entry, `Fiber.prepare`.
  - `guard.zig`: canary, `in_host`, SIGSEGV on `sigaltstack`, abandon trampoline, hand-declared
    `ucontext_t`.
  - `sched.zig`: run queue, timers, `spawn`/`join`/`take`/`sleep`/`park`/`wake`, abandon hook, `pump`.

  None of them contains code specific to the test platform.
- **`sched.zig` is generic over the glue.** It is `Sched(R)`, where `R` provides `Callable`, `callUnit`,
  `incref` and `decref`, so the real host can plug in its own glue. `sched.zig` re-exports `fiber` and
  `guard`. A host imports one module, so there is one copy of the guard's thread-local state; importing
  `fiber.zig` and `guard.zig` as separate modules would duplicate it.
- **Task bodies.**
  - `thunk`: `{} => Box({} -> a)`. The host keeps the result.
  - `unit`: `{} => {}`, the shape of `start!`.
  - `native`: a host function with an optional `drop` that runs if the task is abandoned.

  The test platform's Box variant (`spawn_box!`, mode 6) is a `native` body in the test host, not
  in `sched.zig`.
- **Stacks are taken at the first resume, not at spawn.** 10,000 children that run one after the other
  reuse 2 stacks. Mode 7 takes 6 to 9 ms (the spike took 101 to 162 ms, with one `mmap` per child). If
  many tasks park at once, each still gets its own lazily committed stack.
- **Minimal scope.** When a task ends, its finished children are released: result thunks are decref'd and
  their ids go stale. Unfinished children are detached and released when they end. `join` of a stale id
  gives `canceled`, which is 2 to Roc. Phase 11 replaces this with real scopes that cancel and wait.
- **Bug found and fixed: double abandon.** After a guard hit, the hook drops the spawn closure on the static
  abandon stack. That runs `roc_dealloc`, and its canary saw an `sp` below the fiber's limit, so it
  abandoned the task a second time. `guard.abandon` now clears the running-fiber state before it calls
  the hook.
- **The canary also runs in `roc_dealloc`.** Every host entry uses `guard.enterHost()`. Abandoning there is
  as safe as in `roc_alloc`, because no host state has been touched yet.
- **Mode 5 without the canary depends on the stack size.**
  - The spike saw a fatal fault inside malloc in 5 of 5 runs. This host, with the default 8 MiB stack,
    faults in Roc code and abandons the task gracefully.
  - With a 4 MiB stack it is fatal every time (5 of 5 runs, at `--opt speed` and at `--opt dev`): the
    controlled exit 3, "stack overflow inside host code on a task".
  - The step checks both: exit 3 at 4 MiB, and 0 or 3 at 8 MiB. The canary-on runs are graceful 3 of 3.
- **`app.roc`, mode 4.** The crash condition was known at compile time. That gives an "unconditional
  condition" warning, and `roc build` then exits 2. The condition now depends on the mode
  (`numbers(mode * 5)`).
- **Glue.** `tests/desktop/fiberpf/glue/roc_platform_abi.zig` was generated with
  `tools/roc/roc glue <roc-norm9>/src/glue/src/ZigGlue.roc …`. `ZigGlue.roc` has not changed since
  `2dd7d74` (Nov 12), and the output is byte-identical to the spike's glue.
- **`Big.roc`** (mode 3, 16 KiB frames) is generated at build time by `genbig.py 1024 <out>`. The build
  stages it with `app.roc` and `pf/`, so no generated file is committed.

## Open issues

- **Phase 5's `roc.zig`** must call `guard.enterHost()`/`leaveHost()` in `roc_alloc`, `roc_realloc` and
  `roc_dealloc` and in every hosted function. On a fiber, `roc_crashed` must call
  `guard.abandon(.crash)`. The test host `tests/desktop/fiberpf/host.zig` is the model.
- **Timers are a linear list.** Phase 10 needs a min-heap and the virtual clock: `Sched.clock` is already
  a function pointer.
- **`BOINK_TASK_STACK_MB`** is not read yet. `fiber.Config` takes the size.

## Net layer (Zig side of phases 12 and 13)

The completion queue, HTTP(S), the WebSocket IO threads and stdio, built and tested without Roc
or DVUI. `zig build desktop-test-net` runs the unit tests, then `tests/desktop/net/run.sh`: it
makes a self-signed EC certificate in `.tmp/`, starts `tests/desktop/net/servers.py` (HTTP,
HTTPS, ws, wss, each on a free port, each under `timeout 300`), runs the wire tests
(`tests/desktop/net/net_test.zig`, `timeout 300`), then the KeyUpdate case against
`openssl s_server -msg` (`timeout 20`/`30`; it must pass, so `openssl` is required), and kills
the servers. The `tls-records` unit tests run in the same step. `-Ddesktop-tsan` builds the unit
and wire tests with ThreadSanitizer.

- **Files.** `completion.zig`, `http.zig`, `transport.zig`, `ws.zig`, `stdio.zig`, and `net.zig`
  (one module that re-exports them, so tests and the host import a single copy). They are in
  `platforms/desktop/host/`, not `host/net/` as 6.8 and phase 13 say.
- **TLS: the `tls-records` package, no vendored std file (scope change).** 6.9's patched copy of
  `std/crypto/tls/Client.zig` was rejected by the user. `zig/tls-records/` is a standalone Zig
  package (own `build.zig`, `build.zig.zon`, README, UPL-1.0 `LICENSE`; a path dependency of the
  root `build.zig.zon`, so nothing is fetched and the web steps are unaffected): std's
  `tls.Client.init` does the handshake, `split` hands the keys to a sans-IO `Decryptor` /
  `Encryptor` (`docs/gpu/tls-options.md`, option B, hardened: record and plaintext size limits,
  tickets across records, interleaving refused, TLS 1.2 warning alerts and user_canceled ignored,
  `BufferTooSmall` instead of a stall, `fatalAlert`, `alertFor`). `ws.zig` sits on a `Transport`
  interface (`transport.zig`) with two implementations: `Plain` (TCP) and `RecordsTls` (`wss://`).
  `StdTls` was deleted (nothing left to compare: the KeyUpdate test is the comparison, and it now
  passes). `RecordsTls` answers a KeyUpdate(update_requested) at once (the answer shows up in
  `wantWrite()`), sends a fatal alert on a bad record and close_notify on `deinit`, and frees its
  handshake socket buffers after `split` (they are on the IO thread's stack). Per connection it
  keeps a 33 KiB ciphertext input buffer and the outgoing `Wire`. HTTP keeps `std.http.Client`.
  The package's own `zig build wire` (in `zig/tls-records`) runs the echo and `openssl s_server`
  checks (TLS 1.2 and 1.3, KeyUpdate `K`/`k` plus our own KeyUpdate, renegotiation).
- **The transport contract** (the TLS package must implement it): `fd`, `recv(out)` (one
  nonblocking socket read, then every complete record decoded into `out`), `pending()` (complete
  records buffered but not decoded: the loop decodes them before waiting, because no `POLLIN`
  comes for bytes already read), `decode(out)` (no socket read), `write(bytes)` (any length; TLS
  encrypts it at once into records of at most 16 KiB; called only when `!wantWrite()`, which bounds
  the outgoing buffer), `send()` (`MSG_DONTWAIT`), `wantWrite()` (protocol output such as a
  KeyUpdate answer or a fatal alert shows up here too), `recv`/`decode` give `.eof` after a
  close_notify, `deinit()` (best-effort close_notify; does not close the
  fd). The handshake is blocking through a `Blocker` (deadline and abort).
- **Writes never block** (stronger than 6.8's "one frame per turn on POLLOUT"): frames are
  encoded on the IO thread, at most one 64 KiB chunk (`ws.max_chunk`; it was one 16 KiB TLS
  record while std's `flush` could drop data) goes to the transport per turn and only once the
  previous one has left, and the socket write is `MSG_DONTWAIT`. A 70,000-byte frame takes two
  turns.
- **HTTP: a manager thread.** `Io.Future.cancel` blocks until the worker unwinds, so the UI
  thread never calls it. `submit` and `cancel` only touch a locked list and bump a futex; a
  manager thread starts requests (FIFO, below `concurrent_limit`), awaits finished ones,
  cancels canceled and timed-out ones (the cancel interrupts the blocking syscall; the measured
  answer time is 0 to 1 ms) and posts the completions. A canceled request's connection is
  marked `closing` before `Request.deinit`, so it is closed, not drained back into the pool
  (draining could block after the cancel was acknowledged); the server sees the close.
  `Io.Threaded.concurrent_limit` is `2 * limit + 8`, since DNS and connect run `io.async` work
  on the same pool.
- **Timeout** counts from `submit`, including time queued (status 1).
- **CA bundle**: loaded once (`Http.ensureCa`, first HTTPS or wss) into the client's
  `ca_bundle`, so `std.http.Client` never rescans; `Options.ca_file` (`Options.fromEnv` reads
  `BOINK_CA_FILE`) is added to the system bundle. WebSockets use the same bundle and lock. The
  certificate expiry check uses the time of that load (std behavior).
- **Zig 0.17 has no connect timeout** in `Io.Threaded` (`netConnectIpPosix` panics "TODO" with a
  timeout). The WebSocket connect runs `HostName.connect` as an `io.concurrent` future and
  cancels it on the deadline or on `release`.
- **Zig 0.17 has no `std.Thread.Mutex`**: `completion.Lock` (futex mutex) and
  `completion.Signal` (futex counter with timeout) replace it.
- **Thread stacks.** The test binary's static TLS is about 256 KiB (PT_TLS 0x40038) and
  `pthread_create` takes it out of each thread's stack: 64 to 256 KiB stacks failed with EINVAL.
  The manager, stdio threads and pool use 1 MiB, WebSocket IO threads 2 MiB (virtual, lazily
  committed).
- **Receive-type waits** (`ws.receive`, `stdio.readLine`) never hand the payload to the
  completion: a `ready` completion (status 200) tells the scheduler to call the operation again,
  and the message or line stays queued until that call. That is how "a canceled receive loses
  nothing" holds without any cancel handshake (tested).
- **Closing semantics follow roc-websocket 0.0.5+**: a peer's Close is echoed at once when the
  inbox is empty, else when a `receive` or `close` finds it empty; a peer Close followed by EOF
  while held still gives `Closed { by: peer, clean: true }`. `close!` while closing gives
  `Closing`; a send over `max_message` gives `TooLarge(len)` (status 6); after the closure every
  call gives `Closed`. A handle after `release` gives `Closed { 1001, by: us }`.
- **Bug found by the tests and fixed**: frames left unparsed in the inbox buffer while the inbox
  was full were not resumed when the app made room between the loop's two lock sections, so the
  thread waited for a `POLLIN` that never came (backpressure test, 2 of 5 runs). The loop now
  re-checks for a whole buffered frame before it waits.

Results (ReleaseSafe; debug in parentheses), all against local servers:

| Test | Result |
|---|---|
| Unit tests (`net-unit`) | 12 of 12 pass (completion FIFO with 4 producers x 2000, lock, frames, accept key, close codes, transport, stdio pipe) |
| HTTP: POST with headers and body, 503, 5 MB body, chunked 300 KB, gzip, redirect, keep-alive (5 requests, 1 connection), GET with a body refused | pass |
| 5 HTTPS requests of 400 ms at once, CA from a file | 411 to 413 ms (594 ms) |
| Cancel in flight | completion 0 to 1 ms after `cancel`; the server counts the abort |
| Timeout 300 ms on a 3 s request; limit 2 with 4 requests of 300 ms; connection refused; cancel while queued | status 1 in < 1.5 s; 645 ms, max running 2; status 0; status 2 |
| 3 WebSockets (ws, ws, wss) x 1000 echoed messages (every 100th 70,000 bytes) with 5 HTTP requests at once | 6.6 MB each way, 440 to 515 ms, all checked in order |
| Backpressure (inbox 16, server floods 3000) | 16 queued, reading paused, then all 3000 in order |
| Canceled `receive` | the message stays queued |
| Fragments with a Ping inside, automatic Pong, app Ping, keepalive (100 ms), no Pong (300 ms), 1 MB binary | pass; 5 Pings in 550 ms; closed 1006 by transport after 400 ms |
| Peer close 4001, our close 3000, invalid close, control too long, Closing, 403 refused, connection refused, masked server frame (1002), over max_message (1009), send over max_message, release while connecting, subprotocol | pass |
| KeyUpdate against `openssl s_server -msg` with `RecordsTls` | pass: our KeyUpdate answer leaves with no data queued, the server logs it and decrypts our next record under the new key |
| `tls-records` unit tests (in this step) | 14 of 14 pass |
| TSan (`-Ddesktop-tsan`): unit tests, all wire tests incl. the 3 x 1000 duplex test and KeyUpdate | 0 warnings; 47 s with the build. The tests start one throwaway thread before the first resource baseline, since TSan starts a background thread at the first `pthread_create` |
| Clean shutdown | every wire test checks threads and fds back to the baseline after `deinit` (within 3 s), and `std.testing.allocator` reports no leak |
| `zig build desktop-test-net` total | 15 s wall, 211 MB max RSS (debug); 5 runs in a row all pass. With `RecordsTls` (ReleaseSafe): 3 runs in a row all pass, 13.4 s each when cached (30 s with the build); duplex test 371 to 504 ms |

### Open issues

- The `tls-records` limits come from std's handshake: no ALPN, TLS 1.2 only with ECDHE_RSA
  (a TLS-1.2-only ECDSA server fails), no client certificates; the handshake blocks (bounded by
  the connection deadline, canceled by `release`).
- `stdio.deinit` detaches a writer stuck in `write()` on a full pipe after `flush_timeout_ms` and
  leaks its queue (bounded, at exit only).
- A WebSocket client closes TCP right after the closing handshake instead of waiting for the
  server to close first (RFC 6455 7.1.1 SHOULD).
- Phase 12/13 wiring: map `Fail.status()` and `connect_status` to the kinds 20 to 28 answers,
  release connections at scope end, drop completions whose `seq` is stale.
