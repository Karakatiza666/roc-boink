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
- **`SHP_TASK_STACK_MB`** is not read yet. `fiber.Config` takes the size.
