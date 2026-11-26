# Boink specs, walks, soak and model fuzzing

Design only (2026-11-26), read against the tree at `694668d`. Items 4 and 5 of `docs/BOINK_VS_ROC_SIGNALS.md` section 9. Step prefixes: SP (specs, walks, soak) and FZ (model fuzzing). roc-signals (RS) is read at `57a4137`.

## 1. Decision

| Item | Decision |
|---|---|
| Format | RS's `.scm` syntax: `(test NAME (setup ...) (steps ...))`, the same file extension, the same names for the steps Boink shares with RS. Boink adds its own checks (law, calls, allocs, same node) and host steps in `(only HOST ...)` blocks |
| Where | Beside each app: `examples/<app>/specs/*.scm`; for a test app, `tests/<suite>/specs/*.scm` beside it (as RS `examples/*/specs/`) |
| Parser | One parser, in Roc: a new package `packages/spec` (`Scm.roc`, `Step.roc`). The TestHost and web runners import it. The same package emits a canonical step-line form; the desktop (Rust) and DVUI (Zig) drivers read that form with the tokenizer they have today |
| Runners | Four: TestHost (Roc model, no browser), web (`roc-playwright`), desktop (Blitz harness and task driver), DVUI (`script.zig`). One verdict line per step; the gate compares them |
| Walks, soak | DVUI's monkey mode becomes the shared `--walk SEED STEPS`; soak is a walk with a high step count and an allocation bound, outside the default gates |
| Fuzz | Seeded loops with a step limit in `zig build test` (keyed plan, LIS, read pages after H3), each against a slow model. Zig `--fuzz` only by hand, never in a gate |

## 2. What exists today

| Part | Today | Source |
|---|---|---|
| TestHost | A pure Roc model of the block host: `start`, `fire_on` (CSS-like selector, nth, event), `lawful`, `evals`, `writes`, `count`, `tasks`. It runs no task; `run_task!` runs one task to its end with a scripted `Await` | [source] `packages/core/TestHost.roc:72-171`, `packages/core/Await.roc:33` |
| TestHost DOM | A printed HTML string and an element list with tag, class, id. No roles, accessible names, input values or focus | [source] `packages/core/TestHost.roc:540`, `:590`, `:669` |
| Web e2e | 37 Roc programs in `tests/e2e`, 16 in `examples/todomvc/tests`, on `roc-playwright` 0.15.1. 81 `Browser.eval!` calls (JavaScript strings), 39 `Browser.law!`, 7 `Browser.allocs!` | [measured] `grep` of `tests/e2e/*_test.roc`, `examples/todomvc/tests/*.roc` |
| Web e2e time | 12 to 16 s per test, most of it the build of each test program; 52 tests took 562 s in one job | [source] `.tmp/ci/e2e-web.log`, `scripts/ci.sh:20` |
| JS reads | Engine stats (`app.stats.calls`, `ops`, `write`, `app.subs()`, `taskFailures`, `dropped`), node identity (`window.n7 = ...`), ports, `history.back()`, select values | [measured] the 81 calls |
| Parity | A shared line language on two hosts: the desktop harness and `tests/e2e/parity.mjs` (Node Playwright, JS). 53 scripts with `.expected` files; `web: STEP` lines for the web only | [source] `tests/e2e/parity.mjs:1-50`, `platforms/desktop/host/src/uiscript.rs:15` |
| Desktop | Blitz harness (`--boink-ui`, window, IME, wheel, drag, rects, `until`, `delta`, `dev save`) and task driver (`--script`, the DVUI vocabulary on a text DOM). 110 `.txt` scripts | [source] `uiscript.rs:690-1179`, `platforms/desktop/host/src/script.rs:1-20`; [measured] `find tests/desktop -name '*.txt'` |
| DVUI | `script.zig`: one script language, engine only (`dvui-test-engine`) or through DVUI's testing backend (`dvui-test-walk`). `expect law`, `expect calls`, `monkey SEED STEPS`, `--boink-seeds A..B`. 56 `.txt` scripts | [source] `platforms/dvui/host/script.zig:94`, `:463`, `platforms/dvui/host/main.zig:311-316` |
| `roc-playwright` | Selector strings (`page.find`), click, fill, check, key press, hover, `is_visible`, `has_text`, `has_value`, `has_attribute`, `is_checked`, `is_disabled`, `has_count`, `has_url`, `go_back`, `with_routes!` with `Hold` and `release!`, `evaluate!`. Not there: select an option, focus, blur, a fake clock, storage reads | [source] `~/.cache/roc/packages/3tP6sNB4.../Playwright.roc:416`, `:750`, `:801`, `:1176`, `:1872` |
| Keyed plan | `plan` has two paths: a linear scan when `old.len <= 8`, an open-address hash else; then `lis.markStay`. 6 + 4 fixed unit tests | [source] `hostlib/engine/keyed.zig:43`, `:53`, `:66`; `lis.zig:12` |
| Read pages | Not built. H3 design: `pageMask` caches a mask per page, keyed by `DEPS`, `WPATHS` and `seen` | [source] `docs/BOINK_CONSOLIDATE.md` 12.5 |
| RS | One Roc parser (`platform/Scm.roc`, 4,142 lines), native runner on the real engine with a DOM oracle (`Dom.roc`, 3,814; `SpecRunner.roc`, 8,451), 264 specs in the examples, walks, fuzz targets of pure cores (`289f657`) | [measured] `wc -l`, `ls examples/*/specs` |

## 3. The spec format

### 3.1 The subset of RS that Boink takes

| Group | Steps (RS names) | Boink note |
|---|---|---|
| Locators | `(role R :name N)`, `(label T)`, `(text T)`, `(test-id T)` | Boink adds `(css SEL)`: every script today uses CSS selectors, so migration needs it. New specs use the first four. `:nth K` on any locator (today's `@n`) |
| Actions | `click`, `fill`, `check`, `uncheck`, `select-option`, `press`, `focus`, `blur`, `submit`, `navigate`, `back`, `forward`, `pointer-move`, `pointer-down` | Usage in RS specs: click 781, fill 672, focus 208, blur 200 [measured] |
| Checks | `expect-text`, `expect-value`, `expect-visible`, `expect-absent`, `expect-attr`, `expect-no-attr`, `expect-checked`, `expect-disabled`, `expect-focused`, `expect-current-location`, `expect-document-title`, `expect-count` | `expect-count` is Boink's (today's `expect count`) |
| Effects | `stub-http`, `stub-http-reject`, `run-effect N`, `expect-pending-effects N`, `tick-interval`, `emit-port`, `answer-port`, `expect-port-sent` | Manual, as in RS: a request waits for `run-effect` |
| Setup | `initial-location`, `args`, `seed`, `(file NAME TYPE TEXT)` | `args` is today's first `args "..."` line |
| Not taken | Workers, uploads with ranges, `mark-metrics`, report sizes, session storage, visibility, online | No Boink feature or test needs them now; added when one does |

### 3.2 Boink's additions

| Step | Meaning | Today |
|---|---|---|
| `(expect-law)` | The live tree equals the static render of the model, and the debug check found no broken promise | `expect law`, `Browser.law!`, `TestHost.lawful` |
| `(expect-calls N)` | Hole and keys calls of the last mount or refresh | `expect calls`, `app.stats.calls`, `TestHost.evals` |
| `(expect-writes N)` | DOM writes of the last step | `app.stats.ops`, `TestHost.writes` |
| `(expect-allocs SCENARIO)` | Allocation calls and bytes of the last update under the host's limit file | `Browser.allocs!`, `tests/desktop/alloc_limits.txt` |
| `(expect-blocks N)`, `(expect-subs N)`, `(expect-tasks "k"...)` | Live blocks, subscriptions, task nodes | `expect blocks`, `app.subs()`, `TestHost.tasks` |
| `(mark-node LOC NAME)`, `(expect-same-node LOC NAME)` | Keyed reconcile kept the element | `window.n7 = ...` in `keys_test` |
| `(advance MS)`, `(wait MS)` | Virtual time, real time | `advance`, `wait` |
| `(dev-save)`, `(dev-error T)` | Dev mode level 3 | `dev save`, `dev error` |
| `(until MS STEP)` | Repeat a check until it holds (real mode only) | `until MS expect ...` |
| `(only HOST... STEP...)` | Steps for some runners only. Hosts: `native`, `web`, `desktop`, `dvui` | `web: STEP` lines |
| Host steps in `only` | `size`, `scheme`, `motion`, `ime`, `wheel`, `drag`, `expect-rect`, `screenshot`, `delta`, `bench`, `labels`, AT-SPI checks | Desktop and DVUI vocabularies |

Rule: a step outside `only` is a core step. Every runner implements every core step, or the parser refuses the spec for that runner with the step's name. No silent skip. The web runner is the reference for the meaning of a core DOM step, as in RS.

### 3.3 Example

```scheme
(test "Counter: two clicks up, one down"
  (steps
    (click (role button :name "+"))
    (expect-calls 1)
    (click (role button :name "+"))
    (click (role button :name "-"))
    (expect-text (label "count") "1")
    (expect-law)
    (only desktop dvui (size 320 200))))
```

### 3.4 Verdict lines

Every runner prints the same lines for a spec (SP1 defines them, `packages/spec/Native.roc`; SP2 and SP3 print equal ones). One line per step of the runner (`Step.for_host`), numbered from 1:

```
test "Counter: two clicks up, one down"
ok 1 expect-text css "div" "+0-"
ok 2 click role button "+"
fail 3 expect-calls 1 # 8:5: got 2
skip 4 expect-writes 1
failed at step 3 of 4
```

| Line | Meaning |
|---|---|
| `test "NAME"` | First line: the spec's name, quoted as in the canonical lines |
| `ok N STEP` | Step N passed. `STEP` is the step's canonical line (`Emit.step`) |
| `fail N STEP # L:C: REASON` | Step N failed: its line and column in the `.scm`, and why. A failure ends the run |
| `skip N STEP` | A step after the failure |
| `passed N of N`, `failed at step K of N` | Last line |
| `error L:C: MESSAGE` | The spec does not parse, or has a core step this runner refuses; no step lines |

The gate compares everything before ` # `; the reason after it is the runner's own words. Locators search the app's root (the web runner scopes them to `#app`).

## 4. Parser

| Choice | For | Against |
|---|---|---|
| Roc, `packages/spec` (chosen) | Two Roc runners match on a typed `Step`; walks in TestHost use it; RS's `Scm.roc` is a shape to follow; an app's test module gets a spec with `import "specs/x.scm" as x : Str` and parses it in `roc test` | The Rust and Zig drivers need an emitted form |
| Zig, in `zig/boink` or `hostlib` | DVUI calls it directly; Rust through the engine's C surface; `boink` is a fast binary | Both Roc runners need a second reader of an emitted form; the typed step list is lost on the Roc side, where most runners are |

How each runner gets the steps:

| Runner | Path |
|---|---|
| TestHost | `Spec.parse(text)` then `NativeRunner.run(steps, view, model)` in an `expect` or in a small runner app |
| Web | `tests/spec/web.roc` (basic-cli, `roc-playwright`) imports `packages/spec`; built one time, it runs every spec given on the command line in one browser, one page per spec |
| Desktop, DVUI | `tests/spec/emit.roc FILE.scm...` prints canonical step lines (one step per line, today's tokens: words, quoted strings, `@n`). `scripts/desktop.sh` and `build.zig` run it once per test run into `.tmp/spec/` and give the lines to `--boink-ui`, `--script` or `--boink-test` |

The canonical lines are the union vocabulary of today's three dialects, with one name per step (SP3 renames the drivers' verbs where they differ). They are an interchange form, never written by hand.

## 5. Native runner (TestHost)

| Need | Design |
|---|---|
| DOM model | `packages/spec/Dom.roc`: an element tree from a new `TestHost.dom` (tag, attributes, text, children), with roles (implicit roles of `button`, `a[href]`, `input` types, headings, `label`), accessible names (`aria-label`, `label for`, text content), `hidden` and `display:none` as not visible. Runner state per input: value, checked, focus |
| Actions | `fill` sets the value and fires `input` with the text; `check` toggles and fires `change`; `click` on a submit button fires `submit` on its form; focus moves fire `focus`/`blur`. Each maps to `TestHost.fire_on` |
| Effects | `stub-http` stages an answer; a task gets an `Await` that takes the staged answer of its request (`Await.scripted`, extended with the spec's stubs). Timers and subscriptions: `tick-interval` and `advance` call `fire_on` on the `every` element |
| Time | Virtual only: `advance MS` moves a counter; `NOW` answers from it |
| Limit | TestHost cannot suspend a direct-style task (Roc has no coroutine). A task runs to its end at its start, with the answers staged before. So `run-effect N` only checks that request N was answered, and `expect-pending-effects` is not a native core step. A spec that interleaves requests (an ABA spec) puts those steps in `(only web desktop dvui ...)`. The desktop and DVUI simulation hosts suspend on fibers, so they run every step [inferred] |
| Boink checks | `expect-law` is `lawful`; `expect-calls` is `evals`; `expect-writes` is `writes`; `expect-allocs` is not native (no allocator): refused for `native` |
| Built (SP1) | `TestHost.dom` (a `Node` tree; each element and subscription has an identity kept while it stays mounted, for focus, field state and `expect-same-node`), `TestHost.dispatch` (the web host's bubbling: the element and its ancestors, nearest first, one refresh each). `packages/spec/Dom.roc` (roles, names, visibility, locators, a CSS subset), `packages/spec/Native.roc` (`Native.check(source, view, model)` gives the verdict lines of 3.4). An app runs its specs in an `expect`: `examples/counter.roc` with `examples/counter/specs/counter.scm`, run by `roc test examples/counter.roc` |
| Found in SP1 | A `Ctx` handler cannot run in a pure step, and an effectful runner cannot see what it starts either: `Ctx` and `Io` give `{}` and Roc has no mutable cell, so a request, a port send, a URL push or a task the app starts never reaches the runner. So `stub-http` only stages a stub, a step that reaches a `Ctx` handler fails with that reason, task nodes do not run, and `run-effect`, `answer-port`, `expect-port-sent`, `expect-document-title` (Boink has none), `expect-blocks` (TestHost has no blocks), `dev-save` and `dev-error` are refused for `native` (`Step.refusal`). Effects are tested on the web, desktop and DVUI runners. A pure test `Ctx` that records sends (a core change) would lift this |
| Native meanings SP2 matches | `navigate` sets the location and fires the `url` subscriptions (an in-app move, as `history.pushState` then `popstate`, not a page load); `advance` ticks each `every` subscription at the multiples of its period on a clock that starts at 0 (no `frame` ticks); `pointer-move`/`pointer-down` send the data "0 0 0 0 0 0"; `label` finds `aria-label`, `aria-labelledby` and `<label>` (for and around); `text` finds the deepest element whose whole text is the string |

## 6. Web runner

| Step kind | `roc-playwright` |
|---|---|
| Locators | Selector strings to `page.find`: `role=button[name="+"s]`, `text="..."`, `[aria-label="..."]`, `[data-testid="..."]`, CSS as is [inferred: Playwright selector engines; SP2 checks each] |
| Actions | `click!`, `fill!`, `check!`, `uncheck!`, `key_press!`, `hover!`, `navigate!`, `go_back!`, `go_forward!` |
| Checks | Claims with `assert!`: `has_text`, `has_value`, `is_visible`, `has_attribute`, `is_checked`, `is_disabled`, `has_count`, `has_url`, `has_title` |
| Effects | `with_routes!` with a `Hold` rule for each stubbed URL; `run-effect N` is `release!` with the staged `Fulfill`; `stub-http-reject` is `Abort` |
| Missing | `select-option`, `focus`, `blur`, a fake clock, storage reads |
| Fallback | Each missing step is one `evaluate!` in one file, `tests/spec/web/Missing.roc`, with a comment that names the upstream gap. A pull request to `roc-playwright` adds them; each line goes when a release has it |
| Boink checks | One `evaluate!` each on the check host (`app.law`, `app.stats`, `stat_allocs`, `app.subs()`): engine state, not the DOM. These are the only JavaScript strings left in a test |
| Time | The check host gets a manual timer mode (`?manual-time`): timers wait for `app.advance(ms)`, called by `advance`. Same idea as `parity.mjs`'s virtual clock |

## 7. Desktop and DVUI

| Today | `.scm` |
|---|---|
| `click SEL @n`, `type SEL "t"`, `toggle`, `submit`, `key K` | `click`, `fill`, `check`, `submit`, `press` with `(css SEL :nth n)` |
| `expect text/value/checked/attr/count/focus/visible/hidden` | the core checks |
| `expect law`, `expect calls`, `expect blocks`, `tasks` | Boink checks |
| `size`, `scheme`, `motion`, `ime`, `wheel`, `drag`, `pointer`, `rects`, `screenshot`, `delta`, `bench`, `labels`, `dev save` | in `(only desktop ...)` or `(only dvui ...)` |
| Task layer (`sim`, `route`, `ws`, `file`, `advance`) | `stub-http`, `run-effect`, `advance`; the rest in `only` |
| `.expected` parity files | The verdict lines of each runner; equal across runners for core steps |

DVUI renders `window`, `row`, `button`, `label`, not HTML. Role locators reach both through the a11y roles the DVUI and desktop hosts give AccessKit [inferred from `tests/dvui/a11y`, `tests/desktop/a11y`]; a CSS locator is per vocabulary, so a spec that uses one runs only on the hosts of that vocabulary (the parser knows it from `(setup (app ...))`).

## 8. Migration

| Order | What | Stays as a Roc or JS program |
|---|---|---|
| 1 | The first spec: counter, on all four runners | - |
| 2 | Parity scripts (53): already shared; convert mechanically | - |
| 3 | DVUI scripts (56) and desktop task scripts: a converter `tests/spec/from_txt.roc` writes `.scm`; the `.txt` files go in the same commit | `--boink-seeds` goldens stay as data |
| 4 | Desktop harness scripts (m2 to m5, dev, sets): same converter; host steps go in `only` | Rect and pixel goldens stay as files the steps name |
| 5 | Web e2e (53): one test at a time, each a spec beside its app | `jsbench_test`, `biglist_test` (timing), `stress_test` (heap cycles; becomes a soak spec in SP6), the alloc recording mode (`ALLOC_RECORD`) |

## 9. Walks and soak

| Part | Design |
|---|---|
| Generator | From a seed: each step picks a live, enabled element with a handler (click, input, change, submit) or a pending effect (answer it from the app's specs' stubs, or a 503), or a tick. Text from a fixed pool and the values the specs type into that control. As DVUI's `monkey` today [source] `script.zig:463` |
| Start | The setup and steps of a spec, then the walk (`--walk SEED STEPS`, on every runner that has a driver: native, desktop, DVUI; the web runner later) |
| Invariants per step | Render law; no crash; the engine and tree checks; `expect-calls` not checked (no model of the app) |
| At the end | Unmount: no live Roc allocation, no live block or subscription |
| Limits | `STEPS` at most 10,000 (as `--boink-monkey`), a time limit per run of 60 s in gates, the machine's memory cap |
| Gates | Walks: seeds 0 to 9, 200 steps, each app with specs. Soak: 10,000 steps, one seed, by hand or nightly; it also checks that live heap bytes come back to the start value after each add and remove cycle (`stress_test` today) |

## 10. Model fuzzing

| Target | Model (slow, obvious) | Generator | Property | Budget |
|---|---|---|---|---|
| `keyed.plan` | Each new key takes the first old holder of its key, once; LIS length by O(n^2) dynamic programming | Old list of 0 to 48 keys from 1 to 64 names (duplicates likely), new = edits (keep, drop, insert, repeat, swaps, reverse), so both the linear (`<= 8`) and hash paths run | `m4n` and `used` equal the model; `stay` is strictly increasing in old position and as long as the LIS | 20,000 cases, about 1 s [measured, section 11] |
| `lis.markStay` | The same DP | Through `plan`, and direct lists with `NO_MATCH` gaps and `lo > 0` | As above, on `[lo, hi)` | in the same test |
| Keyed apply | TestHost's Roc reconcile (`TestHost.roc:452`) as a second model | The same key edits through an `each` on the DVUI engine-only driver and on TestHost | Same final children, same `writes`, law | With SP walks |
| Read pages (H3) | `mask` computed from scratch at every test, no cache | Ops: add a read path to the last page (a late branch), open a page (spill), make a write set, set `DEPS`/`WPATHS`/`EDITS`, `devSwap` | `pageMask`, `kmask`, `editMask` equal the fresh masks for every page after every op | 5,000 sequences of at most 64 ops |

Runner: a seeded `for` loop over `std.Random.DefaultPrng` in a `test` block, in `zig build test`, fixed seed, so a failure replays. Zig's coverage-guided `--fuzz` uses the same check function, by hand only. CI budget: all FZ targets under 5 s added to `zig build test`.

## 11. Probe result (keyed plan)

A seeded loop (`.tmp/specs-fuzz/keyed_model.zig`, 20,000 cases) against `keyed.zig` and three planted mutants. One bounded run each, under the memory cap.

| Build | Planted fault | Result | Wall time (build and run) |
|---|---|---|---|
| base | none | 20,000 cases pass | 1.37 s |
| m1 | hash path: no `used` check (`keyed.zig:84`) | killed | 0.35 s |
| m2 | LIS chain drops its first link (`lis.zig:23`, `a > 1`) | killed | 0.43 s |
| m3 | linear path: `continue` for `break`, a later old duplicate matches (`keyed.zig:61`) | killed | 0.38 s |

[measured] `.tmp/specs-fuzz/out.txt`. Each mutant fails within its first cases; the full loop takes about 1 s, under the FZ1 budget.

## 12. Alternatives rejected

| Alternative | Reason |
|---|---|
| Keep each host's own format, add a converter | Two formats to keep; the user chose one format |
| Parser in Zig | Section 4: both Roc runners would read an emitted form and lose the typed steps |
| Native runner on the real engine (DVUI engine only) in place of TestHost | The user chose TestHost. The DVUI engine-only driver runs the same specs anyway, so the real engine is covered with full effect semantics |
| Web runner in Node (as `parity.mjs`) | The user chose `roc-playwright`; `parity.mjs` goes after SP4 |
| One Roc program per web test (today) | 12 to 16 s each, mostly the build; one runner built once runs all specs |
| Zig `--fuzz` in gates | Not deterministic in time; seeded loops with a step limit are |

## 13. Steps

| Step | Work | Files | Owner | Gate | Depends on |
|---|---|---|---|---|---|
| SP0 | `packages/spec`: `Scm.roc` (section 3 grammar, errors with line and column), `Step.roc`, `Emit.roc`; `tests/spec/emit.roc` | `packages/spec/`, `tests/spec/` | desktop session | `roc test` of the parser: every step parses, 10 bad specs give their error; emitted lines round-trip | - |
| SP1 | Native runner: `TestHost.dom`, `Dom.roc` (roles, names, visibility), input state, stubs, virtual time; the first spec `examples/counter/specs/counter.scm` | `packages/core/TestHost.roc`, `packages/spec/` | desktop session | The counter spec passes in `roc test`; a mutant (no `+1`) fails it | SP0 |
| SP2 | Web runner `tests/spec/web.roc`, `Missing.roc`, manual timer mode in the check host | `tests/spec/`, `platforms/web/www/runtime.js` | desktop session | Counter spec passes; each locator kind checked once; verdict lines equal SP1's | SP1, after M1 (`runtime.js` held) |
| SP3 | Desktop and DVUI read the canonical lines; one verb per step | `uiscript.rs`, `script.rs`, `platforms/dvui/host/script.zig`, `scripts/desktop.sh`, `build.zig` | desktop session | Counter spec on desktop and DVUI; the four verdict files equal (first gate); old `.txt` suites still pass | SP0 |
| SP4 | Migrate parity, DVUI and desktop scripts (converter, then delete `.txt`); `parity.mjs` goes | `tests/parity`, `tests/dvui`, `tests/desktop`, `tests/spec/from_txt.roc` | desktop session | Same pass set; `expect calls` lines equal; desktop-test-1, desktop-test-2 and DVUI time not over +10 % | SP3 |
| SP5 | Migrate the web e2e tests to specs beside their apps | `tests/e2e`, `examples/*/specs`, `tests/e2e/parts.txt` | desktop session | Same tests pass on web; e2e web time at most 300 s for both parts (today 562 s); native time of all specs under 60 s | SP2 |
| SP6 | Walks (`--walk SEED STEPS`) on native, desktop, DVUI; soak spec for stress | runners, `scripts/ci.sh` | desktop session | Seeds 0 to 9 x 200 steps per app under 120 s total; a planted engine fault (skip one hole refresh) found | SP4, SP5 |
| FZ1 | Keyed plan and LIS model loops (section 10) | `hostlib/engine/keyed_fuzz_test.zig`, `root.zig` | desktop session | The 3 mutants of section 11 killed; under 2 s | - |
| FZ2 | Read pages model loop | `hostlib/engine/compile_pages_test.zig` | desktop session | Mutants: no `seen` key, `EDITS == 0` ignored, no spill retry: each killed; under 2 s | H3.1 |
| FZ3 | Keyed apply: TestHost against the DVUI engine-only driver on generated key edits | `tests/dvui/`, `packages/spec/` | desktop session | Same children and writes for 500 sequences; a mutant in `reconcile` killed | SP3, FZ1 |

## 14. Open questions

| # | Question | Default |
|---|---|---|
| Q1 | The native runner cannot suspend a task (5). Accept `only` blocks for interleaving specs, or move the native runner to the real engine later? | Accept; the DVUI engine-only runner covers interleaving |
| Q2 | Keep the `(css SEL)` locator after migration, or require role/label/text/test-id in new specs? | Keep it; `boink check` warns on `css` in new specs only if the user asks |
| Q3 | Send the missing steps upstream to `roc-playwright`, or keep `Missing.roc`? | Send upstream; keep `Missing.roc` until a release has them |
| Q4 | Soak in gates? | No: by hand or nightly, 10,000 steps |
| Q5 | Specs for DVUI apps whose view differs from the Html app (counter): one spec with role locators, or one spec per vocabulary? | One spec with role locators where the roles agree |

## 15. For BOINK_CONSOLIDATE.md

Rows for 6.2 (paste after the E1 row):

```
| SP0 | `.scm` parser in Roc (`packages/spec`: Scm, Step, Emit) and `tests/spec/emit.roc` (docs/BOINK_SPECS.md) | `packages/spec/`, `tests/spec/` | Parser tests; 10 bad specs give their errors; emitted lines round-trip | - |
| SP1 [C] | Native runner on TestHost: `TestHost.dom`, roles and names, input state, stubs, virtual time; `examples/counter/specs/counter.scm` | `packages/core/TestHost.roc`, `packages/spec/` | Counter spec passes; a mutant fails it | SP0 |
| SP2 | Web runner on `roc-playwright` (`tests/spec/web.roc`), `Missing.roc`, manual timer mode | `tests/spec/`, `platforms/web/www/runtime.js` | Verdict lines equal SP1's | SP1, M1 |
| SP3 | Desktop and DVUI drivers read canonical step lines | `uiscript.rs`, `script.rs`, `platforms/dvui/host/script.zig`, `scripts/desktop.sh`, `build.zig` | Counter spec equal on all four runners | SP0 |
| SP4 | Migrate parity, DVUI and desktop `.txt` scripts; remove `parity.mjs` | `tests/parity`, `tests/dvui`, `tests/desktop` | Same pass set; calls equal; time at most +10 % | SP3 |
| SP5 | Migrate the web e2e tests to specs beside their apps | `tests/e2e`, `examples/*/specs` | Same tests pass; e2e web at most 300 s; native under 60 s | SP2 |
| SP6 | Walks `--walk SEED STEPS` (native, desktop, DVUI) and a soak spec | runners, `scripts/ci.sh` | Seeds 0 to 9 x 200 steps under 120 s; planted engine fault found | SP4, SP5 |
| FZ1 [E] | Keyed plan and LIS against a model, seeded loop | `hostlib/engine/keyed_fuzz_test.zig` | 3 planted mutants killed; under 2 s | - |
| FZ2 [E] | H3 read pages against a no-cache model | `hostlib/engine/compile_pages_test.zig` | 3 planted mutants killed; under 2 s | H3.1 |
| FZ3 | Keyed apply: TestHost against the DVUI engine-only driver | `tests/dvui/`, `packages/spec/` | 500 sequences equal; `reconcile` mutant killed | SP3, FZ1 |
```

Place in 6.1: FZ1 at "any" (no held file except `hostlib/engine` during A4 to A10: after A10). SP0 and SP1 at "any" (new package; SP1 touches `packages/core/TestHost.roc`, held by A4 to A10, so after A10). SP2 after M1. SP3 to SP6 after X3 and before H0 to H3, so the H steps gate on specs. FZ2 with H3.1; FZ3 after SP3.
