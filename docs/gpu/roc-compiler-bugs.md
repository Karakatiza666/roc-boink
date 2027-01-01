# Roc compiler bugs found by the desktop platform

Upstream-ready reports for the Roc compiler crashes and miscompiles this repo hit. Repro files:
`tests/desktop/compiler-repros/<n>-*/` (no build step builds them).

**Upstream status (2026-11-19).** Re-checked with `nightly-2026-11-18-a520eed` (still the newest
nightly; the download is byte-identical to `tools/roc/roc`), its ReleaseSafe build
(`nightly-2026-11-18-a520eed-safe`), a CI build of `main` at 54c51c9 (`release-fast-54c51c92`) and
`nightly-2026-11-15-f25da45`:

- Bug 1: filed, https://github.com/roc-lang/roc/issues/13247 (regression: f25da45 builds it).
- Bug 2: **fixed on `main` at 54c51c9** (`release-fast-54c51c92` prints `[2.0]`); not in a nightly yet,
  not filed. f25da45 is also correct, so it was a regression in a520eed.
- Bug 3: filed, https://github.com/roc-lang/roc/issues/13248 (regression: f25da45 builds it; may be
  the reduced form of the unreduced #13197 / #13207, both `lambda_solve` crashes on a520eed).
- Bug 4: filed, https://github.com/roc-lang/roc/issues/13249 (regression: f25da45 builds it). `main`
  now rejects `requires { [Model : model] for main! : Model => Model }`; the issue uses
  `main! : model => model`, which crashes the same on a520eed and 54c51c9. The safe build names the
  phase: `boxy_lowering`, "types of one storage have different layouts: Io#1.0!({n#inline_slot: u64}) vs []".
- Bug 6: filed, https://github.com/roc-lang/roc/issues/13250 (also crashes on f25da45 and a87808d;
  the safe build reports no errors). Reduced further: one file and a 4-tuple crash every run, so
  "another module" is not needed any more.
- Bug 8 (2026-11-20): filed, https://github.com/roc-lang/roc/issues/13285 (still crashes on
  `nightly-2026-11-19-54c51c9` and a CI build of `main` at 4998816).
- Bugs 5 and 7: not filed.
- Bug 9 (2026-11-20): `roc test` monotype panic on f25da45 only; **fixed in a520eed and on `main` at
  3ff1913** (`release-fast-3ff19139`), so not filed.

**Pin moved to f25da45 (2026-11-20).** The repo now pins `nightly-2026-11-15-f25da45` (`.roc-version`,
`tools/roc/roc`); a520eed stays at `tools/roc-a520eed/roc` for comparison. Re-run of every repro with
both, `-j1`, each under `systemd-run ... MemoryMax=16G timeout 300` (logs: `.tmp/pin/repros/`):

| # | Command | a520eed | f25da45 |
|---|---|---|---|
| 1 | build `--opt=speed` (3 runs `-j1`, 1 run default `-j`) | SIGSEGV (`lir_gen`), 4 of 4 | **builds**, 4 of 4 |
| 1 | `Task.spawn!` without the erasure: `examples/desktop/mirrors.roc` at `--opt=speed` (3 runs `-j1`, 1 default `-j`; a copy of the tree) | SIGSEGV (`lambda_solve`), 4 of 4 | **builds**, 4 of 4 |
| 2 | build `--opt=speed`, run | builds; "hit a runtime error" | **prints `[2.0]`** |
| 3 | build `--opt=speed`, run | SIGSEGV (`lambda_solve`) | **builds, prints `1`** |
| 3 | `examples/tasks_l3/app.roc` (wasm32) and `tests/e2e/task_logic_test.roc` at `--opt=speed` | SIGSEGV (`lambda_solve`), both | **both build**; `tasks_l3_test` and `task_logic_test` pass in the browser suite |
| 4 | build `--opt=dev` | SIGTRAP (exit 133) | **builds** |
| 5 | `await_for.patch` on a copy of the tree, `examples/desktop/counter.roc` at `--opt=speed` | SIGSEGV (`monotype`) | **builds** |
| 6 | `roc check` | SIGSEGV, no work recorded | SIGSEGV, no work recorded (still open) |
| 8 | `roc check` | SIGSEGV (`boxy_lowering`) | SIGSEGV (`boxy_lowering`) (still open) |

So on f25da45 the workarounds of bugs 1, 4 and 5 are no longer needed; they stay in the platform
(harmless, and a later nightly may regress again). The upstream issues stay open: 1, 3 and 4 are
regressions in a520eed, not fixed on a newer nightly.

**Compiler (sections 1 to 7):** `roc version` = `Roc compiler version nightly-2026-11-18-a520eed` (then `tools/roc/roc`, now `tools/roc-a520eed/roc`),
Linux x86_64. The release build has no stack traces ("Cannot print stack trace: stack tracing is
disabled"), so each report gives the phase the crash banner names.

**Run every build with `-j1`.** With the default worker count, bug 1 crashes in about half of the
runs and builds cleanly in the others (seen: 5 of 8, then 3 of 6). With `-j1` every bug below is
deterministic (3 of 3 runs or more each). `tests/desktop/check.sh` builds with `-j1` for that reason.

Commands are run from the repo root. `--specialize` is the compiler's switch between lambda-set
specialization (`yes`, the `--opt=speed` default) and boxy lowering (`no`, the `dev` and `size`
default).

| # | Phase / symptom | Needs | Status in this repo |
|---|---|---|---|
| 1 | SIGSEGV in `lir_gen` | `--specialize=yes` | Fixed: the repro builds on nightly-2026-12-28, and `Task.spawn!` has no workaround. [roc#13247](https://github.com/roc-lang/roc/issues/13247) |
| 2 | Wrong code: "hit a runtime error" | `--specialize=yes` | Not hit by the platform; app code must avoid it. Correct on f25da45 and `main` at 54c51c9 (not filed) |
| 3 | SIGSEGV in `lambda_solve` | `--specialize=yes` | `examples/tasks_l3/app.roc` (web) at `--opt=speed`: builds on f25da45, 890d6c8 and 67e986d (the pin since RN1). [roc#13248](https://github.com/roc-lang/roc/issues/13248) |
| 4 | SIGTRAP, no output | `--specialize=no` | Worked around in `send_effect!` (top-level `write_reply!`; not needed on f25da45). [roc#13249](https://github.com/roc-lang/roc/issues/13249) |
| 5 | SIGSEGV in `monotype` | `--opt=speed` | Worked around in `await_for` (calls the host directly; not needed on f25da45) |
| 6 | `roc check` SIGSEGV, no work recorded | compile-time evaluation | Spike only. [roc#13250](https://github.com/roc-lang/roc/issues/13250) |
| 7 | `roc test` SIGTRAP on an `expect` in the desktop platform's `main.roc` | | Does not reproduce any more |
| 8 | `roc check` SIGSEGV in `boxy_lowering`: an alias and a nominal type with the same name | compile-time evaluation | Found by improve-A (F4). App code must not reuse a type name. [roc#13285](https://github.com/roc-lang/roc/issues/13285) |
| 9 | `roc test` panic in `monotype` ("guarded list invalidated"): a top-level expect compares a nominal record constant with `{}` (field defaults) | `roc test`, `--specialize=yes` | f25da45 only; fixed in a520eed, 890d6c8 and `main`. `packages/dvui/Style.roc` compares two built styles instead. Not filed |
| 10 | `lambda_solve` does not finish: closures that capture a record of closures (a zoom) in a recursive view type with effectful handlers; also a `switch` branch that returns a `focus`, built at run time (repro 14) | `--specialize=yes`, nightly-2026-11-20 and later | Worked around in `Ctx.zoom` (it captures the zoom fields it calls, not the zoom) and in `View.switch_on` (it builds its branches with the switch); a `switch` with a `focus` branch builds slowly (repro 14: 129 s, against about 5 s without the `focus` in the branch). [roc#13686](https://github.com/roc-lang/roc/issues/13686) |
| 11 | Static data panic "an image's type holds a function" (ReleaseFast: SIGTRAP, no output) | `--specialize=no`, nightly-2026-11-27 and later | Avoided: the repo passes `--specialize=yes` to every roc command (`scripts/roc-env.sh`). [roc#13687](https://github.com/roc-lang/roc/issues/13687) |
| 12 | Boxy panic "a completed function's type table depends on runtime inputs" (ReleaseSafe builds) | `--specialize=no`, nightly-2026-11-27 and later | Avoided the same way. [A repro on roc#13611](https://github.com/roc-lang/roc/issues/13611#issuecomment-7405585175) |
| 13 | Boxy panic "an edge's 0 literal arguments do not cover its callee's 1 literal requirements" (ReleaseFast: SIGSEGV in `boxy_lowering`) | `--specialize=no`, nightly-2026-11-27 and later | Avoided the same way. [roc#13688](https://github.com/roc-lang/roc/issues/13688) |
| 14 | `--opt=size` wasm keeps the host's unused Io and task code (about 50 % larger) | `--specialize=no`, nightly-2026-11-18 and later | Avoided the same way. [roc#13690](https://github.com/roc-lang/roc/issues/13690) |
| 15 | SIGSEGV in `monotype` on a build with a syntax error (a race: not every run) | the web dev flavor (`--replace-dep platforms/web/dev.roc`), the build cache | 67e986d and f25da45. `boink dev` shows a crash in place of the error until DW1 (boink runs `roc check` after a roc killed by a signal). Not filed |
| 16 | `roc check` and `roc test` SIGTRAP, no output: a type module whose constant is a core `Each` | `--specialize=no` (the `roc check` default) | 67e986d. Avoided: the repo passes `--specialize=yes` to every roc command (`scripts/roc-env.sh`). Not filed |
| 17 | SIGSEGV in post-check `monotype` on a build (`roc check` passes): an app leaves out a defaulted field (`??`) of a nominal record whose optional field (`?:`) the platform matches with `.?` | `roc build` | 67e986d. Avoided: `App` (`packages/core/App.roc`) has optional fields only (`keep ?:`). Not filed |

**Nightlies after f25da45 (RN1 probe, 2026-12-04).** f25da45, the pin until RN1, builds every app of the repo.
Besides bugs 6 and 8, it crashes on one more input: a top-level constant that reaches, through a function, a call with a
`where` clause whose argument names an unbound name (SIGSEGV in `boxy_lowering`, no error;
[roc#13005](https://github.com/roc-lang/roc/issues/13005), fixed by PR #13086 on 2026-11-16).
boink reports such a name in a template before Roc sees it (BOINK_CONSOLIDATE UB1); plain Roc code
still hits the crash on f25da45. Each newer nightly, on Linux x86_64:

- UB1 fixed: the repro `.tmp/rows3/roc-crash/upstream/run.sh` prints "Nothing is named xyz in this
  scope" and exits 1 in place of the SIGSEGV.
- Probe: `examples/reduced.roc` (the reduced app of `scripts/roc-nightly-probe.sh`),
  `examples/counter_l3/app.roc`, `tables.roc`, `stress.roc` and `todomvc/app.roc` at `--opt=speed`
  (wasm32, `-j1`, `--no-cache`), each its own capped job with a 180 s limit.
- A hang is a build that is still in the compiler after 180 s, at about 110 to 200 MiB (it does not
  grow). The same apps build at `--opt=size` and `--opt=dev`, and in 1 to 4 s on f25da45 and
  54c51c9.

| nightly | UB1 fixed | hang at `--opt=speed` | segfault | macOS asset |
|---|---|---|---|---|
| 2026-11-15-f25da45 (the pin until RN1) | no: SIGSEGV in `boxy_lowering` | no | no | yes |
| 2026-11-18-a520eed | yes | no | `lir_gen`, all five probe apps | yes |
| 2026-11-19-54c51c9 | yes | no | `lambda_solve` on `examples/tasks_l3/app.roc` (bug 3); `lir_gen` on the bug 1 repro | yes |
| 2026-11-20-3b29392 | yes | reduced, tables, stress, todomvc | no | yes |
| 2026-11-21-09f4dc3 | yes | reduced, tables, stress, todomvc | no | yes |
| 2026-11-22-3350b1c | yes | reduced, tables, stress, todomvc | no | yes |
| 2026-11-23-b5c77fc | yes | reduced, tables, stress, todomvc | no | yes |
| 2026-11-24-ff5e544 | yes | reduced, tables, stress, todomvc | no | yes |
| 2026-11-25-d5a4f1e | yes | reduced, tables, stress, todomvc | no | yes |
| 2026-11-26-890d6c8 | yes | reduced, tables, stress, todomvc | no | yes |
| 2026-11-27-f79ae91 | yes | reduced, tables, stress, todomvc | no | yes |
| 2026-11-30-67e986d | yes | reduced, tables, stress, todomvc | no | yes |

The hang starts between 54c51c9 (11-19) and 3b29392 (11-20). On 67e986d, annotating `view : View(Model)`
lets the reduced app build, but tables, stress and todomvc have their annotations and still
hang, so no annotation is a general workaround. On 67e986d, bugs 1, 2 and 3 build and run correctly;
bug 4's platform header (`requires { [Model : model] for main! : Model => Model }`) is a type
error there, as on `main` since 2026-11-19 (see the upstream status above).

The hang is bug 10. With its workaround in `Ctx.zoom` (RN1b), all five probe apps build on 67e986d
at `--opt=speed`: reduced 8 s, tables 6 s, stress 32 s, todomvc 46 s, counter 2 s. They are still
slower than on 54c51c9 (1 to 4 s): of todomvc's 36.5 s, 31.7 s is "Shared Lambda-Set Solving"
(`--timings`).

**Pin moved to 67e986d (RN1, 2026-12-04).** The repo pins `nightly-2026-11-30-67e986d`
(`.roc-version`, `tools/roc/roc`) and passes `--specialize=yes` to every `roc check`, `roc test`,
`roc run` and `roc build`: the scripts take it from `scripts/roc-env.sh` (`ROC_LOWER`), `build.zig`
from `roc_lower`, and boink from `rocArgv` in `zig/boink/src/main.zig` (`boink check`, `build`,
`test`, `run` and `boink dev`). Since roc-lang/roc#13086, roc's default for `roc check`, `roc test`,
`roc run`, `--opt=dev` and `--opt=size` is the Boxy lowering (`--specialize=no`); `--opt=speed`
already specializes. On 67e986d, with RN1b's workaround of bug 10:

- UB1 is fixed (roc#13005): the unbound name is the error "Nothing is named xyz in this scope".
- Bugs 1, 2 and 3 build and run correctly; on 890d6c8 also bugs 6 and 9, bug 8 is the error "The
  type X is being redeclared", and bug 4's platform header is a type error (as on `main` since
  2026-11-19).
- Bugs 11, 12 and 13 need the Boxy lowering. With `--specialize=yes` their repros build at
  `--opt=size` and `--opt=dev` (11 and 13 on the ReleaseFast nightly, 12 on its ReleaseSafe build);
  with the default they exit 133 (11), 139 (13) and panic (12, ReleaseSafe). With the Boxy
  default `roc check` also crashes on 16 boink goldens; with the flag boink-test passes.
- Every `examples/*.roc` (36) and `examples/*_tpl/app.roc` (16) builds at `--opt=size` and at
  `--opt=dev` with `--specialize=yes`, each its own capped job. `--opt=dev`: 0 to 2 s each (41 s
  for all 52), at most 284 MiB (Boxy: 31 s, 232 MiB). `--opt=size`: 1 to 4 s, except stress 19 s
  and the two apps with `{#await}` parts, `parts` and `plain_await`, 94 s each; at most
  342 MiB (Boxy: 1 to 3 s, 217 MiB).
- Web apps at `--opt=size` are about as small as on f25da45 (bug 14, roc#13690): the plain
  flavor's counter is 144,033 B with `--specialize=yes` and 225,969 B with the Boxy default
  (f25da45: 151,845 B). The release sizes against the f25da45 record are in the CHANGELOG entry of
  RN1 and in `perf/sizes.tsv`.
- At `--opt=speed` builds take longer than on f25da45 (`-j1 --no-cache`, wasm32: todomvc 46 s,
  stress 32 s, where f25da45 takes 1 to 4 s).
- basic-webserver 0.22.0, built for f25da45, checks and runs on it (`scripts/e2e-deploy.sh`,
  `RELEASE_GATE=1 scripts/release-apps.sh`).

**Nightlies from 2026-11-27-f79ae91 on** do not build our apps with the Boxy lowering
(`--opt=size` and `--opt=dev` without `--specialize=yes`): bugs 11, 12 and 13, all three first seen
in f79ae91 and not in 890d6c8 or f25da45. On 67e986d, 8 of the 36 `examples/*.roc` fail at both
(derived, ports, reduced, review, settles, stopwatch, storage, stress). The repo passes
`--specialize=yes`, so it does not hit them; their repros stay in `tests/dvui/compiler-repros/11-*`
to `13-*` for a move back to the Boxy lowering.

---

## 1. SIGSEGV in `lir_gen`: a list of closures, spawned through a hosted `Box` of a closure, from closures made by `List.map`

**Upstream:** https://github.com/roc-lang/roc/issues/13247

**Repro:** `tests/desktop/compiler-repros/1-lir-gen-closure-list/` (a platform with one hosted
function, `pf/{main,Host,Task}.roc`, and `app.roc`, 50 lines in all).

```roc
# pf/Task.roc
Task :: [].{
	Io : (U64 => U64)

	spawn! : Task.Io, (Task.Io => a) => U64
	spawn! = |io!, child!| {
		_ = io!(0)
		Host.spawn!(Box.box(|{}| child!(io!)))   # Host.spawn! : Box(({} => a)) => U64
	}
}

# app.roc
first! = |io, children|
	match children {
		[child!] => Task.spawn!(io, child!)
		_ => 0
	}

main! = |io| {
	fs = [1].map(|url| |c| first!(c, [|_| url]))
	for f! in fs {
		_ = f!(io)
	}
	0
}
```

**Command:**

```
roc build --no-cache -j1 --opt=speed --target=x64glibc --output=out.a tests/desktop/compiler-repros/1-lir-gen-closure-list/app.roc
```

**Actual:**

```
Segmentation fault (SIGSEGV) in the Roc compiler.
Fault address: 0x7cb049110004

Work in progress on thread 227133 (main), outermost first:
  post-check    lir_gen
```

**Expected:** an archive (`roc check` reports no errors).

**Depends on:** lambda-set specialization. `--opt=speed` and `--opt=size --specialize=yes` crash;
`--opt=speed --specialize=no`, `--opt=dev` (also with `--specialize=yes`) and `--opt=size` build.
Without `-j1` it crashes in about half of the runs. Each of these makes it build: calling `child!`
directly instead of boxing it for the hosted function; dropping the `io!(0)` call before the box (or
moving it after `Host.spawn!`); `first!` taking one closure instead of a list; a literal outer list
(`[|c| first!(c, [|_| 1])]`) instead of one made by `List.map`; boxing the child first
(`b = Box.box(child!)` then `Box.unbox(b)(io!)` in the thunk).

**How the platform hit it:** `Task.all!`/`Task.race!` take `List(Io(s) => Try(a, e))`, loop over it
and `spawn!` each child (`spawn!` calls `io.is_scripted!()` and boxes the child for
`Host.spawn!`). App code crashed when one combinator ran inside another's child, or inside a closure
from `List.map`: `Task.all!(io, urls.map(|u| |c| Task.race!(c, [|d| get!(d, u), |d| get!(d, "x")])))`,
`Task.all!(io, [|c| Task.race!(c, [..]), ..])`, a `race!`-based `timeout!` called from a `panel!`
inside `all!` over a map (the old `dashboard`). A single `all!`/`race!` over a literal list of
different closures builds. **Workaround:** `spawn!` boxes `child!` before anything else and calls
the unboxed function (`platforms/desktop/Task.roc`).

---

## 2. Miscompile: `List.map` over a list of capturing closures gives "hit a runtime error"

**Upstream:** fixed on `main` at 54c51c9 (`release-fast-54c51c92`); not filed

**Repro:** `tests/desktop/compiler-repros/2-list-map-closures/main.roc` (no header: the default
platform).

```roc
main! = |_args| {
	n = 1
	got = [|c| c + n].map(|ch| ch(1))
	echo!(Str.inspect(got))
	Ok({})
}
```

**Command:**

```
roc build --no-cache -j1 --opt=speed --output=out tests/desktop/compiler-repros/2-list-map-closures/main.roc && ./out
```

**Actual:** builds; running it prints

```
Roc application crashed with this message:

	hit a runtime error

Backtrace:
  roc__p114abd4f68fda187153a6ee917f6c4e5 main:3:13
  (the same line repeated)
```

**Expected:** `[2.0]` (what `--opt=dev`, `--opt=size`, `--opt=speed --specialize=no` and
`roc --opt=interpreter` print).

**Depends on:** lambda-set specialization: `--opt=speed` and `--opt=size --specialize=yes` miscompile;
`--opt=dev --specialize=yes` is correct. A closure that captures nothing
(`[1, 2, 3].map(|_| |c| c + 1).map(|ch| ch(1))`) is correct, and so are `List.fold` and a `for` loop
over the same list. `[1, 2, 3].map(|url| |c| url + c).map(|ch| ch(1))` fails the same way (also with
`List(U64)`).

**In this repo:** `Task.roc` never maps over a list of closures (`all!`/`race!` use `for`). App code
that calls a list of closures should use `for` or `fold`, not `map`, until this is fixed.

---

## 3. SIGSEGV in `lambda_solve`: two closures that call a function returning a tuple and return a closure over it

**Upstream:** https://github.com/roc-lang/roc/issues/13248

**Repro:** `tests/desktop/compiler-repros/3-lambda-solve-tuple/main.roc` (default platform, all pure).

```roc
pair : U64, ({} -> {}) -> (U64, U64)
pair = |n, f|
	if n == 0 {
		_ = f({})
		(0, 0)
	} else {
		(n, n)
	}

task : U64 -> (Str -> Str)
task = |x| {
	got = pair(x, |{}| {})
	|_| got.0.to_str()
}

main! = |args| {
	h = if args.len() == 9 |a| task(a) else |a| task(a + 1)
	echo!(h(0)("x"))
	Ok({})
}
```

**Command:**

```
roc build --no-cache -j1 --opt=speed --output=out tests/desktop/compiler-repros/3-lambda-solve-tuple/main.roc
```

**Actual:**

```
Segmentation fault (SIGSEGV) in the Roc compiler.
Fault address: 0x8046e3d80

Work in progress on thread 227168 (main), outermost first:
  post-check    lambda_solve
```

**Expected:** a program that prints `1` (as `--opt=dev`, `--opt=size` and
`--opt=speed --specialize=no` build it).

**Depends on:** lambda-set specialization: `--opt=speed` (native, `--target=x64glibc` and
`--target=wasm32`) and `--opt=size --specialize=yes` crash; `--opt=dev --specialize=yes` builds.
Needs all of: two different functions that call `task` (`task` itself as one branch still
crashes; one closure, `h = |a| task(a + args.len())`, builds); `pair` returning a tuple (returning
`U64` builds); the `if` in `pair` with the call of `f` in one branch (calling `f` unconditionally
builds); the returned closure capturing `got` (`|_| "y"` builds).

**How the repo hit it:** `examples/tasks_l3/app.roc` (web block platform) and `tests/e2e/task_logic_test.roc`
at `--opt=speed`, from `deep!` (returns `(good, all)`, takes a `wait!` closure, waits in one branch)
called by `row_task!` from two `on_click_await` handlers that return `|r| { ..r, text: result(got) }`.
Reduced from `tasks.roc` with `.tmp/web/t9.roc` on the web platform first.

---

## 4. SIGTRAP with no output: a local closure that captures a parameter of the app's `Model` type and calls an opaque type's method

**Upstream:** https://github.com/roc-lang/roc/issues/13249

**Repro:** `tests/desktop/compiler-repros/4-boxy-local-closure/` (a platform with no hosted
functions, `pf/{main,Io}.roc`, and `app.roc`).

```roc
# pf/Io.roc
Io(s) :: { write! : (s -> s) => {} }.{
	new : ((s -> s) => {}) -> Io(s)
	new = |w| { write!: w }

	write_at! : Io(s), (s -> s) => {}
	write_at! = |io, f| (io.write!)(f)
}

# pf/main.roc (requires { [Model : model] for main! : Model => Model })
send! : (U64, Model -> Model) => {}
send! = |reply| {
	write_reply! = |io, p| io.write_at!(|m| reply(p, m))
	write_reply!(Io.new(|_f| {}), 200)
}

main_for_host! : {} => {}
main_for_host! = |{}| send!(|_, m| m)

# app.roc
Model : { n : U64 }
main! : Model => Model
main! = |m| { n: m.n + 1 }
```

**Command:**

```
roc build --no-cache -j1 --opt=dev --target=x64glibc --output=out.a tests/desktop/compiler-repros/4-boxy-local-closure/app.roc
```

**Actual:** the compiler dies with SIGTRAP (exit status 133) and prints nothing.

**Expected:** an archive (`roc check` reports no errors).

**Depends on:** boxy lowering: `--opt=dev`, `--opt=size` and `--opt=speed --specialize=no` crash;
`--opt=speed` and `--opt=dev --specialize=yes` build. Also with `--target=x64musl`. Builds when
`send!` takes `(U64, Str -> Str)` instead of the app's `Model`, or when `write_reply!` is inlined
(`io.write_at!(|m| reply(200, m))` directly). The same shape on the default platform (generic
`m` instead of a required `Model`) builds.

**How the platform hit it:** `send_effect!` had `write_reply! = |io, p| ...` capturing `reply`,
called inside the task box: every desktop app crashed at every `--opt` (SIGTRAP at dev and size,
SIGSEGV in `monotype` at speed in the full platform). **Workaround:** a top-level
`write_reply!(io, reply, p)` (`platforms/desktop/main.roc`).

---

## 5. SIGSEGV in `monotype`: an `Await` closure that captures the platform's `Io` of the same block

**Repro:** not reduced to a standalone program (a tiny platform with the same shape,
`Io`/`Await`/`io_for`/`await_for`/`Io.of_task`, builds). In this repo:
`tests/desktop/compiler-repros/5-monotype-await-io/await_for.patch` against `platforms/desktop/main.roc`
(the commit that has this file), then build any desktop example:

```
git apply tests/desktop/compiler-repros/5-monotype-await-io/await_for.patch
roc build --no-cache -j1 --opt=speed --target=x64glibc --output=out.a examples/desktop/counter.roc
git apply -R tests/desktop/compiler-repros/5-monotype-await-io/await_for.patch
```

The patch makes `await_for(block)` build `io = io_for(block)` and call `io.op!` in the closure it
gives `Await.new`:

```roc
await_for = |block| {
	io = io_for(block)
	Await.new(|kind, n, a, _, c| { status: io.op!(kind, n, a, c).status, body: [] })
}
```

where `io_for(block)` is an `Io(Model)` whose `start!` field calls `io_for(block)` again inside a
boxed closure, and `await_for(block)` is called from the `ctx_for(block)` record's `send!` field
inside a boxed closure given to a hosted function; core `Io.of_task` then builds an `Io` from that
`Await`.

**Actual:**

```
Segmentation fault (SIGSEGV) in the Roc compiler.
  post-check    monotype
```

**Expected:** an archive.

**Depends on:** `--opt=speed` only (`dev` and `size` build).

**Workaround in the platform:** `await_for` calls the hosted `Host.call!` directly instead of going
through `io_for(block)`.

---

## 6. `roc check` SIGSEGV: compile-time evaluation of a deep recursion with big frames in another module

**Upstream:** https://github.com/roc-lang/roc/issues/13250

**Repro:** `tests/desktop/compiler-repros/6-check-comptime-overflow/{main.roc, Big.roc}` (default
platform). `Big.big` recurses `n` levels; each level keeps an 8-tuple and folds a list of its fields.

```roc
# main.roc
import Big

main! = |args| {
	r = if args.len() == 2 0 else Big.big(100_000_000, 7)
	echo!(r.to_str())
	Ok({})
}
```

**Command:**

```
roc check --no-cache -j1 tests/desktop/compiler-repros/6-check-comptime-overflow/main.roc
```

**Actual:**

```
Segmentation fault (SIGSEGV) in the Roc compiler.
Fault address: 0x0

No compiler work was recorded on thread 227403 (main).
```

**Expected:** the compile-time crash report that the compiler gives for the same call outside the
`if` (`echo!(Big.big(100_000_000, 7).to_str())`): "This definition crashed during compile-time
evaluation ... This Roc program overflowed its stack memory", and no crash of the compiler. (The
recursion is meant to overflow at run time: the fiber spike tests a big-frame stack overflow in a
child.)

**Depends on:** the frame size (the original note: an 8-tuple crashes every run, a 4-tuple one run
in three; `big = |n, x| if n == 0 x else big(n - 1, x) + 1` in the module builds and passes), the
call being in a branch, and `Big` being another module (the same definitions in one file report the
stack overflow properly).

---

## 7. `roc test` SIGTRAP on an `expect` in `platforms/desktop/main.roc` (no longer reproduces)

Phase 4 saw `roc test platforms/desktop/main.roc` die with SIGTRAP and no message for any top-level
`expect` in that file (even `expect no_payload(7).status == 7`), while expects in the platform's
other modules ran. On the current platform (with the workarounds of bugs 4 and 5 and also with each
reverted), the same `expect` passes (`All (28) tests passed`). Not reported.

---

## 8. `roc check` SIGSEGV in `boxy_lowering`: an alias and a nominal type with the same name

**Upstream:** https://github.com/roc-lang/roc/issues/13285 (filed 2026-11-20; no duplicate found).
Found by improve-A (`docs/gpu/improve-A-model.md`, F4) in
`.tmp/improve-A/stub/apps/crash_dup_name.roc` (a desktop app with `Explorer : {..}` and
`Explorer := [].{ view : View(Explorer) .. }`), reduced here to 10 lines on the default platform.

**Repro:** `tests/desktop/compiler-repros/8-check-alias-nominal-same-name/main.roc`.

```roc
X : U64

X := [].{
	one = 1
}

y : U64
y = X.one

main! = |_args| Ok({})
```

**Command:**

```
roc check --no-cache -j1 tests/desktop/compiler-repros/8-check-alias-nominal-same-name/main.roc
```

**Actual (every run, 3 of 3 on each):** `nightly-2026-11-15-f25da45` (the pin until RN1), `nightly-2026-11-18-a520eed`,
`nightly-2026-11-19-54c51c9` (the newest nightly), CI builds of `main` `release-fast-3ff19139` and
`release-fast-4998816a` (2026-11-20):

```
Segmentation fault (SIGSEGV) in the Roc compiler.
Fault address: 0x8

Work in progress on thread ... (main), outermost first:
  post-check    boxy_lowering
```

Exit 139; no diagnostic is printed before the crash. (The unreduced app crashes in `boxy_lowering` on
a520eed and in `monotype` on f25da45.) The ReleaseSafe nightly `nightly-2026-11-19-54c51c9-safe`
exits 134 in type-check: "panic: checked artifact invariant violated: local lookup pattern 18 is not
reached by the checked bodies".

**Expected:** "The type X is being redeclared ... But X was already declared", and no crash.

**Depends on:** the alias coming first (nominal first, alias after: the error is reported); the same
name (renaming the alias checks clean); a top-level constant that uses a member of the nominal type
(`y : U64` + `y = X.one`, or unannotated `y = X.one + 0`, or a function member `y = X.f(1)`; unannotated
`y = X.one` and the same definition inside `main!` report the error properly). The alias's type and the
nominal's backing do not matter.

**Aside (not filed):** while reducing, a headerless file with no `main!` crashes the same way
(`post-check boxy_lowering`) even when it is just `y : U64` / `y = 1`, so the repro keeps `main!`.

**In this repo:** nothing hits it; app code must not give an alias and a nominal type the same name.

## 9. `roc test` panic in `monotype`: a top-level `expect` compares a nominal record constant with `{}` filled by field defaults

**Upstream:** not filed: **fixed** in `nightly-2026-11-18-a520eed` (the newest nightly) and on `main`
at 3ff1913 (CI build `release-fast-3ff19139`, the `roc-base-linux` artifact of a PR run whose head
is `main` plus 4 CI-only commits). Only the pin, `nightly-2026-11-15-f25da45`, crashes. No open
issue matches ("guarded list invalidated" finds only closed `lambda_mono` reports).

Found in the Dvui rework (DESIGN.md "Batch 1: Dvui rework"): `expect Style.new == {}` at the end of
`packages/dvui/Style.roc`.

**Repro:** `tests/desktop/compiler-repros/9-test-default-field-eq/main.roc`.

```roc
S := { a : U32 ?? 0 }.{
	is_eq : _
}

value : S
value = { a: 0 }

main! = |_args| {
	echo!(if value == {} "equal\n" else "different\n")
	Ok({})
}

expect value == {}
```

**Command:** `roc test --no-cache -j1 tests/desktop/compiler-repros/9-test-default-field-eq/main.roc`

**Actual (f25da45, every run, also `--opt=interpreter` and `--opt=speed`):**

```
Work in progress on thread ..., outermost first:
  post-check    monotype
thread ... panic: guarded list invalidated: monotype.Type.Store.tags: span start=6 len=0 exceeds current_len=4
```

(The unreduced `Style.roc` reports `monotype.Type.Store.spans` with varying, sometimes garbage, span
starts.) **Expected:** `All (1) tests passed`, as a520eed and `main` print.

**Only under `roc test`.** On f25da45, `roc check` passes, and `roc build` (`--opt=dev`, `speed`,
`size`, `interpreter`, with `--specialize=yes` and `no`) builds and the binary prints `equal` for
every equivalent program tried: the same comparison in `main!`, in a top-level constant
(`same = value == {}`), in a function, against a value known only at run time, and as an `expect`
inside `main!`. `roc test --specialize=no` passes.

**Depends on:** a top-level `expect` whose `==` has a top-level constant of the nominal record type on
one side and a record literal that relies on a `??` default on the other (`{}`). `value == { a: 0 }`
passes; a local `x : S` compared with `{}` inside the expect passes; the constant built with `{}` or
with `{ a: 0 }` crashes alike. `main!` is not needed.

**In this repo:** `Style.roc`'s expect compares two built styles instead (`Style.new.pad(1) != Style.new`).
Nothing to do once the pin moves past f25da45.

---

## 10. `lambda_solve` does not finish: closures that capture a record of closures, in a recursive view type with effectful handlers

**Upstream:** https://github.com/roc-lang/roc/issues/13686. #12763 (closed) is a different hang;
PR #13632, "Delay lambda-set instantiation images", touches the same area.

**Compilers:** builds in under 1 s on `nightly-2026-11-15-f25da45` (the pin until RN1) and
`nightly-2026-11-19-54c51c9`. From `nightly-2026-11-20-3b29392` to `nightly-2026-11-30-67e986d` the
build is still in `post-check lambda_solve` after 150 s (memory flat at about 26 MiB). The range
54c51c9..3b29392 merges the `lss-lambda-set-polymorphism` branch ("Discover lambda-set instances as
the solver's last step", "Lower each function per lambda-set instance instead of cloning bodies").

**Repro:** `tests/dvui/compiler-repros/10-lambda-solve-zoom-capture/` (`main.roc`, `platform/main.roc`,
`platform/View.roc`; `run.sh ROC [seconds]` writes the empty wasm host object
`platform/targets/wasm32/host.wasm` from base64, then builds). The phase comes from a SIGSEGV sent to
the running compiler: its crash report names `post-check lambda_solve`.

**Command:** `roc build -j1 --no-cache --opt=speed --target=wasm32 --output=out.wasm main.roc`

**Needs, all of them** (on 67e986d, each removed alone builds):

- a recursive view type whose variants hold an attribute in a list (`El`), a closure that returns a
  view (`Switch`) and an attribute directly (`Sub`);
- an attribute that holds an effectful handler taking a `Ctx`, a record of closures;
- a polymorphic `lift : View(a), Zoom(s, a) -> View(s)` whose lifted handler calls
  `ctx_zoom : Ctx(s), Zoom(s, a) -> Ctx(a)`, and closures in `ctx_zoom` that capture the whole zoom
  record `z`;
- an unannotated top-level `view` that the platform requires. (In the repo's apps the hang also
  happens with every value annotated: tables, stress, todomvc.)

It is growth, not an endless loop: in larger variants, a `Ctx` with one closure field instead of two
built in 12 s, one without the `Each` variant in 127 s. `--specialize=no` crashes on the unreduced
app instead (SIGSEGV in `boxy_lowering`, not reduced). `--opt=dev` and `--opt=size` build.

**In this repo:** `Ctx.zoom` reads `z.get`, `z.over` and `z.step` once and its closures capture those
fields, not `z`, as the lifted closures of `Lift` already do (Y0e). On the repro the same change
turns the hang into a build of under 1 s, and all the probe apps build on 67e986d (see "Nightlies
after f25da45" above). `Lift.lift_act_with` and the `Await` lift still capture the zoom to call
`Ctx.zoom`: making them capture fields too (through a `Ctx.zoom` that takes the fields) took stress
from 32 s to 11 s and todomvc from 46 s to 33 s, but is not in.

**A second shape (RN1, 67e986d):** a view built inside a closure that the view calls at run time,
with a lifted part in it: a `switch` branch that returns a `focus` (or `focus_try`). Without an
effectful handler and with RN1b's change, `lambda_solve` still does not finish (examples/dvui/pages
at `--opt=speed`: no end after 600 s; `--opt=dev` with `--specialize=yes` builds in 1 s). The same
view built outside the closure builds in about 5 s. Repro:
`tests/dvui/compiler-repros/14-lambda-solve-switch-branch-focus/` (`run.sh ROC [seconds]`, the
repo's packages and the DVUI platform, x64glibc object, no host). The standalone platform of repro
10 does not show it, with or without an attribute and an `each` in the branch. **In this repo:**
`View.switch_on` (and so `Html.switch_on`, `Dvui.switch_on`) builds every branch when the switch
is built, not in its closure, so a top-level view's branches are built when the app is compiled;
examples/dvui/pages builds in 5 s. `switch` (by a key string) cannot know its branches before
they show: a `switch` branch that returns a `focus` builds slowly at `--opt=speed`. On 67e986d
(2026-12-06) the repro finishes in 129 s (peak 194 MiB), against about 5 s with the `focus`
outside the branch. An earlier "no end after 60 s" came from a limit that was too short.

## 11. Static data panic "an image's type holds a function": a recursive tag union value nested directly in a function-holding constant

**Upstream:** https://github.com/roc-lang/roc/issues/13687; a comment adds that the same shape is also a silent miscompile at
`--opt=size` and `--opt=dev` under Boxy:
https://github.com/roc-lang/roc/issues/13687#issuecomment-7413060773. The repo's
`--specialize=yes` (route B, `scripts/roc-env.sh`) avoids the miscompile as well as the panic.

**Compilers:** first bad `nightly-2026-11-27-f79ae91`, also `nightly-2026-11-30-67e986d`; not on
`nightly-2026-11-26-890d6c8` or `nightly-2026-11-15-f25da45`. Only `--opt=size` and
`--opt=dev` with the Boxy lowering (`--specialize=no`, their default); `--opt=speed` and
`--specialize=yes` build. The ReleaseFast nightly exits with SIGTRAP
(133) and prints nothing; the ReleaseSafe build of 67e986d panics with `static data invariant
violated: an image's type holds a function`.

**Repro:** `tests/dvui/compiler-repros/11-static-image-recursive-child/` (`run.sh ROC [seconds]
[opt]`, size by default): `view = View.Show(|_| "1", View.Text("x"))`.

**In this repo:** any view with `show` (`Html.show`, `View.show`) held by a top-level constant hits
it on those nightlies with the Boxy lowering: `view = show(|m| m.on, text("x"))` is enough. The
repo passes `--specialize=yes` (`scripts/roc-env.sh`), with which it builds.

## 12. Boxy panic "a completed function's type table depends on runtime inputs": a closure that takes a nominal `Ctx(s)` whose `s` occurs only in a function field

**Upstream:** a standalone repro for #13611,
https://github.com/roc-lang/roc/issues/13611#issuecomment-7405585175

**Compilers:** first bad `nightly-2026-11-27-f79ae91`, also 67e986d (the pin); not on 890d6c8 or
f25da45. The ReleaseSafe build of 67e986d panics at `--opt=size` and `--opt=dev`; the ReleaseFast
nightlies build this small repro (as #13611 reports for its small app). `--opt=speed` and
`--specialize=yes` build, also on the ReleaseSafe build.

**Repro:** `tests/dvui/compiler-repros/12-boxy-type-table-nominal-arg/` (`run.sh ROC [seconds]
[opt]`): `view = View.probe("x")`.

## 13. Boxy panic "an edge's 0 literal arguments do not cover its callee's 1 literal requirements": an unannotated record-of-closures constant read in an unannotated view

**Upstream:** https://github.com/roc-lang/roc/issues/13688, with a comment:
https://github.com/roc-lang/roc/issues/13688#issuecomment-7413061447

**Compilers:** first bad `nightly-2026-11-27-f79ae91`, also 67e986d (the pin); not on 890d6c8 or
f25da45. ReleaseFast: SIGSEGV (exit 139) at `--opt=size` and `--opt=dev` (in a larger app, fault
address 0x4 in post-check `boxy_lowering`); `--opt=speed` and `--specialize=yes` build.

**Repro:** `tests/dvui/compiler-repros/13-boxy-literal-poly-record-constant/` (`run.sh ROC
[seconds] [opt]`): `rows_lens = { get: |m| m.rows }` and
`view = View.text_of(|m| (rows_lens.get)(m).len().to_str())`, neither annotated.

**In this repo:** the probe's reduced app (`scripts/roc-nightly-probe.sh`, an unannotated `rows_lens`)
crashes the same way on 67e986d at `--opt=size` and `--opt=dev` (SIGSEGV in `boxy_lowering`, fault
address 0x4).

## 14. `--opt=size` keeps the host's unused Io and task code: web apps about 50 % larger

**Upstream:** https://github.com/roc-lang/roc/issues/13690

**Compilers:** from `nightly-2026-11-18-a520eed` on (also 890d6c8 and 67e986d); not on
`nightly-2026-11-15-f25da45`. Since #13086, `--opt=size` lowers with Boxy unless
`--specialize=yes` is given. Under Boxy a closure that is created but never called keeps its
body, so the wasm keeps the hosted functions it reaches and their JS imports (`js_io`, `js_wait`).

**In this repo:** counter at `--opt=size`, plain flavor: 151,845 B on f25da45, 225,969 B on 67e986d
with the default, 144,033 B with `--specialize=yes`. The repo passes the flag (`scripts/roc-env.sh`).

## 15. SIGSEGV in `monotype`: a dev-flavor build of a template module with a syntax error

**Upstream:** not filed.

**Compilers:** `nightly-2026-11-30-67e986d` (SIGSEGV in 4 of 5 rounds of the repro) and
`nightly-2026-11-15-f25da45` (3 of 5). The crash is a race: the other rounds report the errors.
It needs the build cache: with `--no-cache` no run crashed. `--specialize=no` crashes too.

**Shape:** boink's output for a template whose one hole has a syntax error (`{n +}` gives
`(n +).to_str()` in the hole function), built with the web platform's dev flavor
(`--replace-dep platforms/web/main.roc platforms/web/dev.roc`) at `--opt=dev`, as `boink dev`
builds. roc dies with SIGSEGV in post-check `monotype` and prints no error report. `roc check` of
the same file reports the syntax error.

**In this repo:** found by `dev-web` on the RN1 tree: the check "a hole error shows the overlay at
TodoMvc.boink" timed out, because the overlay held the crash and not the error. On f25da45 the
full `dev-web` case passed. DW1 (`zig/boink/src/dev.zig`) runs `roc check` with the same flags
when roc dies by a signal during a dev rebuild, and shows its report.

**Repro:** `tests/dvui/compiler-repros/15-dev-flavor-parse-error-monotype/` (`run.sh ROC [rounds]
[seconds]`; `main.roc` and `Tiny.roc`, 85 lines). Each round has its own fresh cache
(`XDG_CACHE_HOME`): a copy with `n + 1` builds, then the broken one. Then `roc check`.

## 16. `roc check` SIGTRAP: a type module whose constant is a core `Each`, without `--specialize=yes`

**Upstream:** not filed.

**Compilers:** `nightly-2026-11-30-67e986d` (the pin). Other nightlies were not run.

**Shape:** an app on the web platform imports a type module. The `view` constant of the module is
`Each(|_, _, _| [], Text("x"))`, an `Each` of `packages/core/View.roc` with its keys function.
A `TextOf` with a function in place of the `Each` checks.

| Command (a fresh cache each) | Exit | Output |
|---|---|---|
| `roc check main.roc` | 133 (SIGTRAP) | none |
| `roc check --specialize=no main.roc` | 133 (SIGTRAP) | none |
| `roc check --no-cache main.roc` | 133 (SIGTRAP) | none |
| `roc check --specialize=yes main.roc` | 0 | `No errors found` |

`roc test main.roc` and `roc check Page.roc` stop in the same way. Each result is the same on every
run (3 of 3), and the order of the commands on one cache does not change it.

**In this repo:** found with boink's output for a page with a component in a component, where the
inner component has an `{#each}` (three generated modules, 290 lines), checked without the flag.
Not hit by the repo: every roc command gets `--specialize=yes` from `scripts/roc-env.sh`.

**Repro:** `tests/dvui/compiler-repros/16-check-view-each-type-module/` (`run.sh ROC [seconds]`;
`main.roc` and `Page.roc`, 23 lines; `README.md`). Each command has its own fresh cache
(`XDG_CACHE_HOME`).

## 17. SIGSEGV in post-check `monotype`: an app leaves out a defaulted field of a nominal record

**Upstream:** not filed.

**Compilers:** `nightly-2026-11-30-67e986d` (the pin). Other nightlies were not run.

**Shape:** a platform requires `main : App(model)`, a nominal record with a defaulted field
`keep : Ctx.Keep(model) ?? { save: ..., load: ... }` and an optional field `ops ?: U64 -> Str`. The
platform calls `main.keep.save` and `main.keep.load` and matches `main.?ops`. An app that builds
`App.{ init!, view }` (no `keep`, no `ops`) checks, but `roc build` dies with SIGSEGV in post-check
`monotype`. The same app with `keep` builds. Without the optional `ops` and its match, both build.

**In this repo:** found by the FL1 prototype of one Blitz platform: with `keep ?? default` in
core's `App`, every app that left `keep` out crashed in the build. `packages/core/App.roc` declares
`keep ?:` (and `ops ?:`, `dev ?:`), which the platform reads with `main.?keep`.

**Repro:** `tests/dvui/compiler-repros/17-default-field-nominal-monotype/` (`run.sh ROC [seconds]`;
`main.roc`, `with_keep.roc` and `pf/`, 75 lines, on `packages/core`; `README.md`). Each command has
its own fresh cache (`XDG_CACHE_HOME`).

## 18. `roc test` SIGTRAP: the plugin platform's `main.roc`, without `--specialize=yes`

**Upstream:** not filed.

**Compilers:** `nightly-2026-11-30-67e986d` (the pin). Other nightlies were not run.

**Shape:** `roc test platforms/plugin/main.roc`, the expects of the plugin platform (PL1) and of
the modules it imports, dies with SIGTRAP and no output. The shell prints only
`Trace/breakpoint trap (core dumped)`. With `--specialize=yes` the same five expects pass.

| Command (a fresh cache each: `XDG_CACHE_HOME` and `ROC_CACHE_DIR`) | Exit | Output |
|---|---|---|
| `roc test platforms/plugin/main.roc` | 133 (SIGTRAP) | none |
| `roc test --specialize=no platforms/plugin/main.roc` | 133 (SIGTRAP) | none |
| `roc test --no-cache platforms/plugin/main.roc` | 0 | `All (5) tests passed` |
| `roc test --specialize=yes platforms/plugin/main.roc` | 0 | `All (5) tests passed` |

Each result is the same on every run (3 of 3). The tree of PL1 (before PL2 changed the platform's
reply) stops in the same way.

**In this repo:** found by PL2 while it ran the plugin tests by hand. Not hit by the repo: the
`test-roc` step of `build.zig` runs `roc test --specialize=yes` (`roc_lower`) for this file.

**Repro:** none reduced. The command above, in the repository root, on the plugin platform.

## 19. Miscompile: an `insert` after a `match` on `get` of the same `Dict` updates it in place

**Upstream:** not filed.

**Compilers:** `nightly-2026-12-16-0107675` (the pin). Other nightlies were not run.

**Shape:** a method of an opaque `Query(a, e) :: { entries : Dict(Str, {...}), ... }` binds an
entry with `match q.entries.get(key) { Ok(x) => ... }`, then returns
`{ ..q, entries: q.entries.insert(key, ...) }.evict(key)`. The caller still holds `q` (`a` below)
and reads it after the call. With `--specialize=yes` and LLVM (`--opt=speed` or `--opt=size`) the
insert changes the dictionary that `a` holds: `a` reads as the new value.

| Build of `main.roc` | First line |
|---|---|
| interpreter (`roc main.roc`) | `A Loading` |
| `--opt=dev --specialize=yes` | `A Loading` |
| `--opt=speed --specialize=no` | `A Loading` |
| `--opt=speed --specialize=yes` | `A Ready("ann")` (wrong) |
| `--opt=size --specialize=yes` | `A Ready("ann")` (wrong) |

A method that reads only a `Bool` or a field through another method (`q.stale_of(key)`), then
inserts, is compiled right. A smaller type (`Bag(a)`, one `Dict` of records, the same `get`,
`insert` and a conditional `trim`) did not reproduce it.

**In this repo:** found by F11: in the web spec `tests/spec/specs/query.scm` an entry of a
`Query` vanished after a refetch. Reading the fields through helper methods fixed the native
repro, but the web build (wasm32) still went wrong: a debug line showed the `Dict` holding the key
`u/1` twice (`keys` = `u/1,u/1`, `len` 2) after an `insert` of an existing key. So
`packages/core/Query.roc` keeps its entries in a `List` of records with their key (at most `keep`
of them) and reads entry fields through helper methods; it has no `Dict`.

**Repro:** `tests/dvui/compiler-repros/19-dict-insert-after-get-in-place/` (`run.sh ROC
[seconds]`; core's `Query.roc` before the fix, `Remote.roc` and `main.roc`).

## 21. Miscompile: a kernel of one forking service runs the `setup` closure of another service's kernel

Upstream: roc-lang/roc#15076 (a request for a regression test; fixed in nightly-2026-12-25-a513fe5).

Compilers: `nightly-2026-12-16-0107675` (the pin) has it. `nightly-2026-12-25-a513fe5` gives the right
answers for the repro and for the same app on the DVUI platform's three entries.

Shape: core `Worker.kernel(name, setup, run)` stores `setup: |consts| lane_of(setup(consts), run)`
in a record. That lambda has one specialization for each lane context type `c`. `main.services` (an
optional field of a nominal record) lists two forking services; their kernels have different
context types. The platform provides `roc_fork_join`, `roc_kernel` and `roc_service`, in that order,
and `roc_fork_join` matches `main.?services` with `Ok(_)`. Then `roc_kernel` finds the right kernel
record (a `dbg` of its name is right), but its `setup` runs the setup of a kernel of the other
service.

| Build of the repro (`--specialize`, `--opt`) | Answers of "forker" (right: `6 8 10`, empty, `12`) |
|---|---|
| `yes`, `dev` | `0 0 0`, empty, `0` (wrong) |
| `no`, `dev` | right |
| `yes`, `speed` | right |
| `no`, `speed` | right |
| `yes`, `dev`, with `roc_kernel` listed before `roc_fork_join` | right |

In the apps the failing mode moves with the rest of the program:

| App (pinned Roc, `--specialize=yes`) | `--opt=dev` | `--opt=speed` |
|---|---|---|
| web, tests/spec/service/app.roc with `Wide.service` after `Forks.forker` | wrong (`0 0 0 zero 0 0 0`) | wrong (`0 0 0 zero 0 lost: ...`) |
| web, the same with `Wide.service` before `Forks.other` | right | wrong (`1 1 1 zero 1 1 1`) |
| DVUI, app_dvui.roc with `Wide.service` after `Forks.forker` | wrong | right |
| DVUI, the same with `Wide.service` before `Forks.other` | right | right |

A small change elsewhere can hide it: a pure copy of the host loop in a task of the same web app
made the answers right. Without a platform (one `main!` that calls the same three functions) and
with simpler types (one entry that returns a `U8`) it did not reproduce.

In this repo: found in W11 step 5 (perf-010). The kernels of `tests/spec/service/Wide.roc` and
`Forks.roc` in one `main` made the Forks answers wrong on the web, also on the step 2 host. Section 16
of docs/design/perf/worker-fork-join.md also saw services mixed up when `Worker.service` wrapped its
step in `forking`. Workaround (perf-forkbug): `Worker.Kernel.setup` is a `Box` of the function
(`Box.box` in `Worker.kernel`, `Box.unbox` in `kernel_step` and `run_turn`), so the call is an erased
call and not a lambda-set dispatch. With it the repro, the web app and the DVUI app give the right
answers in both modes. tests/spec/service/app.roc and Services.roc list `Wide.service` after
`Forks.forker`, so `tests/spec/specs/service.scm` fails without the workaround (web dev and speed,
DVUI dev).

Also found here: `roc test --specialize=yes packages/core/main.roc` (and `Worker.roc` alone) died
with SIGSEGV in post-check `monotype` since W11 step 1 (79e1b00a). The cause was the test kernel
`no_lane` of `Worker.roc`, whose setup is only a `crash`, so its context type was free. A named
setup with the type `List(U8) -> {}` fixed it (all 419 core expects pass). Not reduced further.

Repro: `tests/dvui/compiler-repros/21-fork-kernel-other-service/` (`run.sh ROC ZIG [ZigGlue.roc]`;
`pf/W.roc` is a reduced copy of core `Worker`, `host.zig` drives the service "forker" as the hosts
do; the glue is made with `roc glue` at each run).
Minimal repro (the body of #15076): `minimal/` there, 3 files and 36 lines with the C host, no glue or Zig (`run.sh ROC` prints `1`, or `105` when wrong).
