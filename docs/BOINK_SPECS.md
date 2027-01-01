# Boink specs, walks, soak and model fuzzing

Design only (2026-11-26), read against the tree at `694668d`. Items 4 and 5 of `docs/BOINK_COMPARISONS.md` 2.9. Step prefixes: SP (specs, walks, soak) and FZ (model fuzzing). roc-signals (RS) is read at `57a4137`.

## 1. Decision

| Item | Decision |
|---|---|
| Format | RS's `.scm` syntax: `(test NAME (setup ...) (steps ...))`, the same file extension, the same names for the steps Boink shares with RS. Boink adds its own checks (law, calls, allocs, same node) and host steps in `(only HOST ...)` blocks |
| Where | Beside each app: `examples/<app>/specs/*.scm`; for a test app, `tests/<suite>/specs/*.scm` beside it (as RS `examples/*/specs/`) |
| Parser | One parser, in Roc: a new package `packages/spec` (`Scm.roc`, `Step.roc`). The TestHost and web runners import it. The same package emits a canonical step-line form; the desktop (Rust) and DVUI (Zig) drivers read that form with the tokenizer they have today |
| Runners | Five: TestHost (Roc model, no browser), web (`roc-playwright`), desktop (Blitz harness and task driver), DVUI (`script.zig`), and macOS (6.3: the Linux and the Swift test hosts, on the `.boink` apps of the macOS vocabulary). One verdict line per step; the gate compares them |
| Walks, soak | DVUI's monkey mode becomes the shared `--walk SEED STEPS`; soak is a walk with a high step count and an allocation bound, outside the default gates |
| Fuzz | Seeded loops with a step limit in `zig build test` (keyed plan, LIS, read pages after H3), each against a slow model. Zig `--fuzz` only by hand, never in a gate |

## 2. What exists today

| Part | Today | Source |
|---|---|---|
| TestHost | A pure Roc model of the block host: `start`, `fire_on` (CSS-like selector, nth, event), `lawful`, `evals`, `writes`, `count`, `tasks`. It runs no task; `run_task!` runs one task to its end with a scripted `Await` | [source] `packages/core/TestHost.roc:72-171`, `packages/core/Await.roc:33` |
| TestHost DOM | A printed HTML string and an element list with tag, class, id. No roles, accessible names, input values or focus | [source] `packages/core/TestHost.roc:540`, `:590`, `:669` |
| Web e2e | 37 Roc programs in `tests/e2e`, 16 in `examples/todomvc_l3/tests`, on `roc-playwright` 0.15.1. 81 `Browser.eval!` calls (JavaScript strings), 39 `Browser.law!`, 7 `Browser.allocs!` | [measured] `grep` of `tests/e2e/*_test.roc`, `examples/todomvc_l3/tests/*.roc` |
| Web e2e time | 12 to 16 s per test, most of it the build of each test program; 52 tests took 562 s in one job | [source] `.tmp/ci/e2e-web.log`, `scripts/ci.sh:20` |
| JS reads | Engine stats (`app.stats.calls`, `ops`, `write`, `app.subs()`, `taskFailures`, `dropped`), node identity (`window.n7 = ...`), ports, `history.back()`, select values | [measured] the 81 calls |
| Parity | A shared line language on two hosts: the desktop harness and `tests/e2e/parity.mjs` (Node Playwright, JS). 53 scripts with `.expected` files; `web: STEP` lines for the web only | [source] `tests/e2e/parity.mjs:1-50`, `platforms/blitz/host/src/uiscript.rs:15` |
| Desktop | Blitz harness (`--boink-ui`, window, IME, wheel, drag, rects, `until`, `delta`, `dev save`) and task driver (`--script`, the DVUI vocabulary on a text DOM). 110 `.txt` scripts | [source] `uiscript.rs:690-1179`, `platforms/blitz/host/src/script.rs:1-20`; [measured] `find tests/blitz -name '*.txt'` |
| DVUI | `script.zig`: one script language, engine only (`dvui-test-engine`) or through DVUI's testing backend (`dvui-test-walk`). `expect law`, `expect calls`, `monkey SEED STEPS`, `--boink-seeds A..B`. 56 `.txt` scripts | [source] `platforms/dvui/host/script.zig:94`, `:463`, `platforms/dvui/host/main.zig:311-316` |
| `roc-playwright` | Selector strings (`page.find`), click, fill, check, key press, hover, `is_visible`, `has_text`, `has_value`, `has_attribute`, `is_checked`, `is_disabled`, `has_count`, `has_url`, `go_back`, `with_routes!` with `Hold` and `release!`, `evaluate!`. Not there: select an option, focus, blur, a fake clock, storage reads | [source] `~/.cache/roc/packages/3tP6sNB4.../Playwright.roc:416`, `:750`, `:801`, `:1176`, `:1872` |
| Keyed plan | `plan` returns early when a list is empty, and else finds the keys in an open-address hash table (no linear scan); then `lis.markStay`. Unit tests in `keyed_test.zig`, the seeded FZ1 in `keyed_fuzz_test.zig` | [source] `hostlib/engine/keyed.zig:108`, `:117`, `:60`; `lis.zig:12` |
| Read pages | Not built. H3 design: `pageMask` caches a mask per page, keyed by `DEPS`, `WPATHS` and `seen` | [source] `docs/BOINK_CONSOLIDATE.md` 12.5 |
| RS | One Roc parser (`platform/Scm.roc`, 4,142 lines), native runner on the real engine with a DOM oracle (`Dom.roc`, 3,814; `SpecRunner.roc`, 8,451), 264 specs in the examples, walks, fuzz targets of pure cores (`289f657`) | [measured] `wc -l`, `ls examples/*/specs` |

## 3. The spec format

### 3.1 The subset of RS that Boink takes

| Group | Steps (RS names) | Boink note |
|---|---|---|
| Locators | `(role R :name N)`, `(label T)`, `(text T)`, `(test-id T)` | Boink adds `(css SEL)`: every script today uses CSS selectors, so migration needs it. New specs use the first four. `:nth K` on any locator (today's `@n`) |
| Actions | `click`, `dblclick`, `fill`, `check`, `uncheck`, `select-option`, `press`, `focus`, `blur`, `submit`, `navigate`, `back`, `forward`, `pointer-move`, `pointer-down` | Usage in RS specs: click 781, fill 672, focus 208, blur 200 [measured] |
| Checks | `expect-text`, `expect-value`, `expect-visible`, `expect-absent`, `expect-attr`, `expect-no-attr`, `expect-checked`, `expect-disabled`, `expect-focused`, `expect-current-location`, `expect-document-title`, `expect-count` | `expect-count` is Boink's (today's `expect count`) |
| Effects | `stub-http` (with `:after`, `:chunks`, `:every`), `stub-http-reject`, `run-effect N`, `expect-pending-effects N`, `expect-request`, `tick-interval`, `emit-port`, `answer-port`, `expect-port-sent`, `answer-js`, `emit-js`, `expect-js-call`, `expect-js-listening`, `emit-component` (6.26) | Manual, as in RS: a request waits for `run-effect`; a task's request is answered from its stub (6.22) |
| Setup | `initial-location`, `args`, `seed`, `(file NAME TYPE TEXT)` | `args` is today's first `args "..."` line; Boink adds `(page PATH)` and `(hosts HOST...)` (6.6), and `(bare)` (6.11) |
| Not taken | Workers, uploads with ranges, `mark-metrics`, report sizes, session storage, visibility, online | No Boink feature or test needs them now; added when one does |

### 3.2 Boink's additions

| Step | Meaning | Today |
|---|---|---|
| `(expect-law)` | The live tree equals the static render of the model, and the debug check found no broken promise. Both are compared in a canonical form (comments dropped, texts joined, attributes sorted; no leaving nodes, no animation phase attributes) that also leaves out the `open` attribute of a `details`: the user toggles it with the summary and the browser owns that state, as it owns a checkbox's checked state before `change`. A `dialog`'s `open` is compared (`tests/parity/specs/details.scm`, `dialog_law.scm`; mutants: the spec host's `details-open-compared`, and in `runtime.js` the details' `open` compared again and `open` left out on every element) | `expect law`, `Browser.law!`, `TestHost.lawful` |
| `(expect-react "NAME" [:at-most KIND...] [:skip KIND...])` | A checkpoint of the reactivity counts (17): the render law and the debug check (a failure fails the step), then one `react` line per counted kind (hole and keys calls, keys, index passes, awaits, settles, updates, tree or DOM writes, task starts, cancels and ends, running tasks, live blocks, calls per hole bucket) over the work since the start of the last action step. Every kind is exact; `:at-most` kinds (deltas, or `all`) at most their golden value; `:skip` kinds are not counted. NAME is unique in the spec. Every runner but macOS | `expect calls`, `expect counters`, `app.stats.*` (RT1c to RT1g move them) |
| `(expect-promise "LINE")`, `(expect-law-fail "render R, live DOM D")` | The debug check told this one broken-promise line since the last `expect-promise`; the render law failed, first where the static render has R and the live DOM D. Web only (6.16) | `app.promises`, `app.law.first` in `promises_test`, `tables_test` |
| `(expect-calls N)` | Hole and keys calls of the last mount or refresh | `expect calls`, `app.stats.calls`, `TestHost.evals` |
| `(expect-writes N)` | DOM writes of the last step | `app.stats.ops`, `TestHost.writes` |
| `(expect-allocs SCENARIO)` | Allocation calls and bytes of the last update under the host's limit file | `Browser.allocs!`, `tests/blitz/alloc_limits.txt` |
| `(expect-blocks N)`, `(expect-subs N)`, `(expect-tasks "k"...)` | Live blocks, subscriptions, task nodes | `expect blocks`, `app.subs()`, `TestHost.tasks` |
| `(expect-no-task-errors)`, `(expect-task-error "TEXT")` | No task failed since the last task check, or exactly one did, with TEXT ("PATH: ERROR"; 6.15) | `app.taskFailures`, `app.taskErrors` |
| `(mark-node LOC NAME)`, `(expect-same-node LOC NAME)` | Keyed reconcile kept the element | `window.n7 = ...` in `keys_l3_test` |
| `(expect-status URL N)`, `(expect-header URL NAME "V")`, `(expect-body-has URL "T")`, `(expect-body-lacks URL "T")`, `(expect-hydrated)`, `(expect-adopted)` | The raw HTTP response of a URL, and hydration with the server's nodes: web only (6.6) | `tests/e2e/hydrate_l3_test.roc` |
| `(advance MS)`, `(wait MS)` | Virtual time, real time | `advance`, `wait` |
| `(dev-save)`, `(dev-error T)` | Dev mode level 3 | `dev save`, `dev error` |
| `(until MS STEP)` | Repeat a check until it holds (real mode only) | `until MS expect ...` |
| `(press [LOC] "Primary+CHORD" [:code "CODE"] [:composing] [:altgraph])` | Row KE0. `Primary+` is the platform's shortcut key: Control on the native, web and Blitz runners off Apple (web: Playwright's `ControlOrMeta`, and `navigator.platform` for a synthetic event; Blitz: `cfg!(target_os = "macos")`), Command on the macOS runner; `Control+` and `Meta+` stay the physical keys. The options come after the chord, in any order, each once (line form: `press focused "Primary+S" :code "KeyS" :composing :altgraph`). `:code` is the physical key (`KeyboardEvent.code`); with it the key text is sent exactly as written, so `"S"` with no `Shift+` models Caps Lock. Without `:code` a runner gives the US place of a letter or digit (`Step.key_code`). `:composing` marks a key of an IME composition, `:altgraph` a held AltGraph. The web runner sends a press with an option as a synthetic `KeyboardEvent` (`Missing.key!`: keydown then keyup, `isComposing`, `modifierAltGraph`; no default action), Blitz as a `BlitzKeyEvent` with `code`, `is_composing` and `Modifiers::ALT_GRAPH`; the native runner puts `:code` in the key data and reads the other two itself. Every host then applies the key rule of row KE1 (docs/RECIPES.md, "Keyboard shortcuts"): a `:composing` key reaches no handler and no key subscription, and `:altgraph` clears `primary` and `alt` off Apple (`tests/spec/specs/keys.scm`). The macOS runner refuses the options (its press is a declared `<shortcut>`), and the DVUI drivers refuse `Primary+` and the options. Errors: `press repeats Primary`, `press :code needs a code, such as "KeyS"`, `press takes :code CODE, :composing and :altgraph, got :X`, `:code is given twice` | Playwright `ControlOrMeta` |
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
    (only blitz dvui (size 320 200))))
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
| `skip "NAME" only HOST...` | The only line: the spec's `(setup (hosts HOST...))` does not name this runner (6.6). It passes and needs no golden |

The gate compares everything before ` # `; the reason after it is the runner's own words. Locators search the app's root (the web runner scopes them to `#app`).

An `expect-react` checkpoint's verdict line is `ok N expect-react "NAME" ...` on every runner; its `react` lines follow it and are no verdict lines: the gate leaves them out of the shared golden, and `scripts/react.sh check` holds their counts to the spec's record, `DIR/NAME.react` (17.5).

**Goldens (SP2b).** Each spec has its verdict lines beside it: `DIR/NAME.verdict` for `DIR/NAME.scm` (for example `examples/counter_l3/specs/counter.verdict`), each line cut at ` # `. Every runner diffs its lines against the same file with `scripts/spec-verdict.sh HOST SPEC OUTPUT`: the native runner with effects in `zig build spec-native` (part of `zig build test`), the web runner in `zig build spec-web`. A failing spec can have a golden too: its `fail` line, cut, and its `skip` lines.

Refusals are not `skip` lines. A runner that refuses a step of a spec prints the `test` line and one `error` line, as 3.2 asks (no silent skip; and the steps after a refused stub could not run anyway). That runner has its own golden, `DIR/NAME.HOST.verdict`, with those two lines, only while it refuses the spec (today `examples/fetch_l3/specs/fetch.web.verdict`, until the web runs HTTP stubs; ports run there since SP5e, 6.15). So the shared golden is the one record of what the spec does, and a refusal is checked like a verdict: a refusal added or removed changes that runner's lines. Every refusal comes from one place, `Step.refusal(step, host)`, which `Step.for_host` and `Step.for_runner` apply to the core steps (with the hint to use an `only` block) and to the steps of the runner's own `only` blocks.

`BLESS=1 zig build spec-native` (or `spec-web`) writes the goldens from that runner's lines: a refusal by the runner to `NAME.HOST.verdict`, any other lines to `NAME.verdict` (and a stale `NAME.HOST.verdict` goes). Both gates also kill a mutant golden (one line changed); `spec-web` kills a mutant `Step.refusal` without its web HTTP line.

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
| Desktop, DVUI | `tests/spec/emit.roc FILE.scm...` prints canonical step lines (one step per line, today's tokens: words, quoted strings, `@n`). `scripts/blitz.sh` and `build.zig` run it once per test run into `.tmp/spec/` and give the lines to `--boink-ui`, `--script` or `--boink-test` |

The canonical lines are the union vocabulary of today's three dialects, with one name per step (SP3 renames the drivers' verbs where they differ). They are an interchange form, never written by hand.

## 5. Native runner (TestHost)

| Need | Design |
|---|---|
| DOM model | `packages/spec/Dom.roc`: an element tree from a new `TestHost.dom` (tag, attributes, text, children), with roles (implicit roles of `button`, `a[href]`, `input` types, headings, `label`), accessible names (`aria-label`, `label for`, text content), `hidden` and `display:none` as not visible. Runner state per input: value, checked, focus |
| Actions | `fill` sets the value and fires `input` with the text; `check` toggles and fires `change`; `click` on a submit button fires `submit` on its form; focus moves fire `focus`/`blur`. Each maps to `TestHost.fire_on` |
| Effects | `stub-http` stages an answer; a task gets an `Await` that takes the staged answer of its request (`Await.scripted`, extended with the spec's stubs). Timers and subscriptions: `tick-interval` and `advance` call `fire_on` on the `every` element |
| Time | Virtual only: `advance MS` moves a counter; `NOW` answers from it |
| Limit | TestHost cannot suspend a direct-style task (Roc has no coroutine). A task runs to its end at its start, with the answers staged before. So `run-effect N` only checks that request N was answered, and `expect-pending-effects` is not a native core step. A spec that interleaves requests (an ABA spec) puts those steps in `(only web blitz dvui ...)`. The desktop and DVUI simulation hosts suspend on fibers, so they run every step [inferred] |
| Boink checks | `expect-law` is `lawful`; `expect-calls` is `evals`; `expect-writes` is `writes`; `expect-allocs` is not native (no allocator): refused for `native`. `expect-react` (17): `calls` and `writes` since the start (`TestHost.total_evals`, `total_writes`: the `evals` and `writes` of every update added), `law` (`lawful`); the other kinds, the hole buckets and `check` are `refused` (TestHost has no engine or task counters, no blocks, no read sets and no debug check: every reachable scope refreshes, so its counts are the model's own) |
| Built (SP1) | `TestHost.dom` (a `Node` tree; each element and subscription has an identity kept while it stays mounted, for focus, field state and `expect-same-node`), `TestHost.dispatch` (the web host's bubbling: the element and its ancestors, nearest first, one refresh each). `packages/spec/Dom.roc` (roles, names, visibility, locators, a CSS subset), `packages/spec/Native.roc` (`Native.check(source, view, model)` gives the verdict lines of 3.4). An app can run its specs in an `expect` (an app that imports `spec`, such as `tests/spec/spec_page.roc`). `examples/counter_l3/app.roc` has no such `expect`, as it names only core and html and builds from the release URLs: `examples/counter_l3/specs/counter.scm` runs on the app itself in `zig build spec-native` (the native runner with effects, golden `counter.verdict`), and on the web, Blitz and DVUI runners |
| Found in SP1 | A `Ctx` handler cannot run in a pure step, and an effectful runner cannot see what it starts either: `Ctx` and `Io` give `{}` and Roc has no mutable cell, so a request, a port send, a URL push or a task the app starts never reaches the runner. So `stub-http` only stages a stub, a step that reaches a `Ctx` handler fails with that reason, task nodes do not run (since NT1 a step that fails while one is mounted refuses the spec with one `error` line: the runner runs a task to its end at once, so a task that waits for virtual time cannot give the other hosts' values), and `run-effect`, `answer-port`, `expect-port-sent`, `expect-document-title` (Boink has none), `expect-blocks` (TestHost has no blocks), `dev-save` and `dev-error` are refused for `native` (`Step.refusal`). Effects are tested on the web, desktop and DVUI runners. A test `Ctx` that records sends would lift this: section 16 (SP1b) designs it |
| Native meanings SP2 matches | `navigate` sets the location and answers as the router's host does, with the event `push\nINDEX\nURL` on the port `boink.nav` (an in-app move, not a page load); `back` and `forward` answer with `pop\nINDEX\nURL`; `expect-document-title` reads the last `title` subscription (`<boink:title>`, "" with none); `advance` ticks each `every` subscription at the multiples of its period on a clock that starts at 0 (no `frame` ticks); `pointer-move`/`pointer-down` send the data "0 0 0 0 0 0"; `dblclick` is two clicks, then `dblclick`, as a browser's (SP5d); a field the user typed in or checked keeps that state until the app writes a new value to the property (`Html.prop_of`, `Html.bool_of`: `runtime.js` PROP and BOOL, `TestHost.Node` `props`), which replaces it; a re-render that keeps the value, or a new value written as an attribute only (`Html.attr_of`), keeps it, as a browser's dirty field (NF1); `check` and `uncheck` read the element they clicked, also when the click removed it, as the web reads `el.checked` of the detached element (NF2); `label` finds `aria-label`, `aria-labelledby` and `<label>` (for and around); `text` finds the deepest element whose whole text is the string |
| Built (SP1c) | Effects natively on the spec platform: `Native.run!` with a recording `Ctx` (section 16, 16.11). `zig build spec-native` builds the app of each spec (`examples/*/specs/*.scm`, `tests/spec/specs/*.scm`, SP2b) against `platforms/spec` (`--replace-dep`), runs it and diffs its lines with the spec's golden (3.4); it is part of `zig build test`. An example's spec with no `(app ...)` tests `examples/NAME/app.roc`, as under `boink test`. `Native.check` (pure, `roc test`) still refuses the effect steps, with the reason that `Native.run!` runs them |

## 6. Web runner

| Step kind | `roc-playwright` |
|---|---|
| Locators | Selector strings to `page.find`, inside `#app`; the selectors SP2 uses are in 6.1 (each kind checked by `tests/spec/specs/locators.scm`) |
| Actions | `click!`, `fill!`, `check!`, `uncheck!`, `key_press!`, `hover!`, `navigate!`, `go_back!`, `go_forward!` |
| Checks | Claims with `assert!`: `has_text`, `has_value`, `is_visible`, `has_attribute`, `is_checked`, `is_disabled`, `has_count`, `has_url`, `has_title` |
| Effects | The page's own hook, `platforms/web/www/test-http.js` (6.22): roc-playwright's `with_routes!` rules are fixed (`Fulfill`, `Abort`, `Continue`, `Hold`) and keep no request, so the hook takes the place of `fetch` in the page, answers a request from its stub on the test clock and keeps what the app sent |
| Missing | `focus`, `blur`, `select-option`, a script on a located element (`submit`, `pointer-down`, `expect-focused`, marks), the focused claim, a key by its name (6.1). The check host's test clock takes the place of a fake clock |
| Fallback | Each missing step is one `evaluate!` in one file, `tests/spec/Missing.roc`, with a comment that names the upstream gap. A pull request to `roc-playwright` adds them; each line goes when a release has it |
| Boink checks | One `evaluate!` each on the check host (`app.law`, `app.stats`, `stat_allocs`, `app.subs()`): engine state, not the DOM. These are the only JavaScript strings left in a test |
| Time | The check host gets a manual timer mode (`?manual-time`): timers wait for `testClock.advance(ms)`, called by `advance` (6.1: a test-only script, not in `runtime.js`). Same idea as `parity.mjs`'s virtual clock |

### 6.1 Built (SP2)

| Part | What it does |
|---|---|
| `tests/spec/web.roc` | `web FILE.scm...`: one browser, one page load for each spec, verdict lines of 3.4 on stdout (exit 1 when a spec failed, 2 on a bad command line). The app is the spec's `(setup (app "DIR/NAME.roc"))` (or `DIR/NAME/app.roc`), served by `serve.mjs` at `/NAME/` from `build/OPT/NAME.wasm`, opened with `?manual-time`. Before the first step the runner sets the location to the spec's `initial-location` (default `/`) with `history.replaceState`, without `popstate`, as the native runner fires no `url` subscription at the start |
| Locators | All inside `#app`: `role` is `#app >> role=R[name="N"s]`, `label` is `internal:label="T"s` (Playwright's `getByLabel`: `aria-label`, `aria-labelledby`, `<label>`), `text` is `internal:text="T"s`, `test-id` is `internal:testid=[data-testid="T"s]`, `css` is `css=SEL`. `:nth K` adds `>> nth=K`; without it a locator must match one element (roc-playwright's strict `find`). `expect-count` counts every match, `:nth` or not, as the native runner |
| Steps | `click`, `fill`, `check`, `uncheck` with the `Element` actions; `press` with `key_press!` (on a locator) or `key_press_targetless!` (on the focus); `pointer-move` with `hover!`; the DOM checks with claims and `assert!` (a claim waits up to 5 s, the page timeout); `expect-no-attr` with `attribute!`; `back` and `forward` with `go_back!` and `go_forward!`, refused past the moves the spec made |
| Boink meanings | `navigate` is an in-app move: `history.pushState` with the entry's index, then the event `push\nINDEX\nURL` on the port `boink.nav` (not a page load); `back` and `forward` go along the browser's history, then the event `pop\nINDEX\nURL`. `advance MS` is `testClock.advance(MS)`, `tick-interval P` is `testClock.tick(P)` (a page with no test clock fails these two steps). `expect-law` reads `app.law` and `app.promises`; `expect-calls`, `expect-writes`, `expect-blocks`, `expect-subs` read `app.stats.calls`, `app.stats.ops`, `app.liveBlocks()`, `app.subs()`. `expect-react` (17) reads the check host's counters in one `evaluate!` (`stat_all(8)` to `stat_all(15)`: the engine's, the live blocks, the DOM ops applied; `stat_all(16)`: the hole buckets), before each action step of a spec with a checkpoint and at the checkpoint; `law` is `app.law`, `check` the broken promises (`app.promises`); `starts`, `cancels`, `ends` and `running` are refused (runtime.js keeps no task counters; `awaits` counts the await starts) |
| `tests/spec/Missing.roc` | The steps roc-playwright 0.15.1 has no call for, as `evaluate!`: `focus`, `blur`, `select-option`, `submit`, `pointer-down`, `expect-focused`, `mark-node`, `expect-same-node`. `Missing.on!` runs a script on the element a selector names, as Playwright's `locator.evaluate`: it waits until the selector matches (`wait_for!` attached, strict: one match, up to the page timeout, with Playwright's error text), then sends the protocol call `evalOnSelectorAll` (`Missing.request!`, which reads its answer as roc-playwright reads its own). Playwright's engines find the elements in the page's main world and the script runs on them in that call; when the count is not 1 there (an update took the element away after the wait), the step fails with the count and the selector, with no retry. Nothing is written into the page. LW1: the runner before numbered every element under `#app` (`data-spec-at`) between two round trips, and an app update that came between them (the autofocus `focus` update, late under load) put the numbers in the render law's live DOM. The raw calls (`call!`: `setViewportSize`, `emulateMedia`, `mouseWheel`, `mouseClick`; `request!`: `addInitScript`, `evalOnSelectorAll`) are those of Playwright 1.64, the driver roc-playwright 0.15.1 speaks (`tools/playwright`). A driver without one, or a call whose shape changed, gives an error answer, and `request!` fails at once with it, naming the call and the version; the run checks `evalOnSelectorAll` first (`Missing.check_calls!`). There is no fallback that writes into the page |
| Waits (LW1) | The runner's init scripts are in every page it opens: `tests/spec/quiet.js` counts what can still reply to the app (real timeouts, intervals and frames, fetches until their body is read, `crypto.subtle.digest`, WebAssembly compiles; `app.tasks()` on a page without the test clock, where a task cannot wait on the clock), and the marks guard (`web.roc` `marks_js`) answers a runner mark in the DOM (an attribute `data-spec-...` under `#app`) with an app update at once, so a runner that writes into the page fails `expect-law` on every run (`tests/spec/specs/marks.scm`). The test clock's timers, intervals and frames wait for `advance`, so they are not counted. A page opens in two waits: the navigation, until the document is there (Playwright's `commit`, within the 5 s page timeout); then in the page the state the steps need, the document loaded and the app mounted (`app.stats`), up to 30 s. A page that loaded with nothing pending and no app fails at once ("the app did not mount: the page loaded, and nothing is pending"); at the limit the error names what was pending (the document's state, `fetches 1`, `wasm 1` ...). `expect-law`, `expect-law-fail`, `expect-promise` and `expect-react` read what all the updates so far left, so they first wait until nothing can reply (`testQuiet.wait`: no timeout, fetch, digest, compile or, without the test clock, task pending; an interval or a frame loop runs as long as the app keeps it, so the wait passes over them; at most 10 s, as OD1's `scripts/boink-ops-diff.mjs`, which shares the script); at the limit the step fails with what was pending, for example `not quiet after 10 s: fetches 1` (`tests/spec/specs/quiet.scm`). The other steps do not wait for quiet: a spec reads a state while a real request is in flight on purpose (`examples/search_l3/specs/search.scm`: "searching...", `(host expect running 2)`), and a claim waits for the state it names. A spec that acts while a reply is on its way reads the law after that act: `app.law` keeps the first failure of every update since the start (`examples/ssr/specs/ssr_hydrated_check.scm` clicks while the greet task waits). The Blitz driver writes nothing into its document, and a reply applies only in a step (the `settle` that ends each step, `pump` in `wait` and `until`), so its law check reads the state the last step left |
| Refused on web, for now | `expect-allocs`, `dev-save`, `dev-error`, `expect-tasks` (no task-node names on the web host; SP5e, 6.15), and host steps of the other runners: the web cases of `Step.refusal` (SP2b), so `Step.for_host(spec, Web)` gives the `error` line, in a core step or in an `(only web ...)` block |
| Test clock (`platforms/web/www/test-clock.js`, SP2c) | A test-only script: `runtime.js` has no test clock code and no hook for one, so a release build pays 0 B. `serve.mjs` puts `<script src="test-clock.js">` before the first script of the page only when the page URL has `manual-time` (the web runner opens each app so). The script replaces the page's `setInterval` and `clearInterval`, so an `every` source (one `setInterval` in `runtime.js`) waits for `testClock.advance(ms)`, which ticks each interval at the multiples of its period on a clock that starts at 0. In a tick, the first `Date.now()` gives the clock's time, so the source gets that time as its data (as `Native.advance`); later calls give the real time. An interval that an earlier tick of the same time stopped does not fire. At most 100,000 ticks in one call. `testClock.tick(ms)` fires the intervals of that period once and gives their count. Without `manual-time` the page has no `testClock` and nothing changes. `testClock.rest()` waits until no smooth scroll runs, 2 s at most; the runner calls it before each key of `press`, because Chromium drops a scroll key that comes before the `scrollend` of the last scroll |
| Gate | `scripts/spec-web.sh` (`zig build spec-web`): `examples/counter_l3/specs/counter.scm`, `tests/spec/specs/locators.scm` (each locator kind once, the test clock, `navigate`), `tests/spec/specs/steps.scm` (each `Missing.roc` step, `press`), and `examples/fetch_l3/specs/fetch.scm` and `examples/ports_l3/specs/ports.scm` (refused on the web, `NAME.web.verdict`) run on the web runner, and each spec's lines must equal its golden (3.4), the golden `zig build spec-native` checks too (SP2b; before it, the gate ran a patched copy of the app to get the native lines). Then four mutants must fail: the `css` locator without the `#app` scope (on `counter.scm`), a page URL without `manual-time`, so no test clock (on `locators.scm`, at its first `advance`), `Step.refusal` without its web HTTP line (on `fetch.scm`), and the counter's golden with one line changed. The test page of the two `tests/spec` specs is `tests/spec/spec_page.roc`; `zig build test` runs its native expect |
| Native and web differ (not in the verdict lines) | `pointer-down` and `pointer-move` send the element's real geometry on the web ("CX CY OX OY W H"), "0 0 0 0 0 0" natively. An upper-case `press` key is Shift and the letter on the web (roc-playwright names keys by `KeyA`), so the key event also has Shift; with `:code` (3.2) the key text is sent as written on every runner |

The roc-playwright calls `Missing.roc` stands in for (none is sent upstream without the user's approval, Q3):

| Call wanted | Signature | Why |
|---|---|---|
| `Element.evaluate!` | `Element(e), Str => Try(Str, e)` (a JavaScript function of the element) | Page JavaScript cannot use Playwright's engines (`role=`, `internal:label=`), so a step on a located element needs it: `submit`, `pointer-down`, `expect-focused`, `mark-node`, `expect-same-node`. With it, `Missing.on!` (the raw `evalOnSelectorAll`) goes |
| `Element.focus!`, `Element.blur!` | `Element(e) => Try({}, e)` | The `focus` and `blur` steps (Playwright `locator.focus`, `locator.blur`) |
| `Element.select_option!` | `Element(e), Str => Try({}, e)` (a value or a label) | The `select-option` step (Playwright `locator.selectOption`); on a `select multiple` the web runner toggles the option, as a Control-click does (FM10) |
| `Element.is_focused` | `Element(AssertError(e)) -> Claim(AssertError(e))` | The `expect-focused` step (Playwright `toBeFocused`), with the claim's wait |
| `Element.dispatch_event!` | `Element(e), Str => Try({}, e)` (an event type) | `submit` (a submit event, not a page load) and `pointer-down` (no `pointerup`) |
| `key_press!` with a key name | `Page(e), Str, Str => Try({}, e)` (a selector and a Playwright key text such as `"Shift+A"`) | `Key` is a closed union: a key outside it (`F13`, `+`, a non-ASCII letter) cannot be pressed, and `"A"` must be Shift and `KeyA` |
| A strict `key_press!` | `Element.press!(Element(e), Str) => Try({}, e)` | `key_press!` on a page selector takes the first match; the other steps need one match |

### 6.2 Built (SP3): the desktop and DVUI drivers

The `.scm` parser stays the Roc one: `Emit.driver` (`packages/spec/Emit.roc`) gives a driver its input, and each driver reads it with the tokenizer it had (`script::tokenize` in Rust, `script.zig`'s `tokenize`), one verb per step. No second s-expression parser.

| Part | What it does |
|---|---|
| `Emit.driver(source, host)` | `Lines`: the lines of `Step.for_host` with only the setup app of the runner's vocabulary, each step line ending with ` # L:C`, its place in the `.scm` (a comment to the drivers' tokenizers; `Emit.read` reads the lines back). `Verdict`: the runner's verdict lines when it runs nothing: the spec does not parse (`error L:C: ...`), a step is refused (`test` and `error`, 3.4), or no app of its vocabulary (`the HOST runner needs ...`) |
| `tests/spec/emit.roc --host H --driver --out DIR` | DIR/NAME.txt (the lines) or DIR/NAME.refused (the verdict lines) per spec; exit 0 for both |
| Apps per vocabulary | `(setup (app PATH) (app PATH dvui))`: one app of each view vocabulary (`Step.finish`); `Step.view_of` (DVUI runs `dvui`, the others `html`) and `Step.app_for` pick the runner's. The native and web gates take the html one. `examples/counter_l3/dvui.roc` is the counter in the DVUI vocabulary, in the web counter's order (+, count, -) |
| Refusals | `Step.blitz_runs` and `Step.dvui_runs` list the steps each driver reads; `Step.refusal` refuses every other step for that host (a new step is refused until a driver reads it), with "the HOST driver does not read it yet", for the HTTP stubs a pointer to the task layer's routes, and for ports "the HOST platform has no ports" (since SP3b, 6.3; the DVUI drivers read the navigation steps since DV3). Each refused spec has its `NAME.blitz.verdict` and `NAME.dvui.verdict` |
| Desktop driver | `platforms/blitz/host/src/specsteps.rs`, a child module of `uiscript` (the headless Blitz harness: real Blitz documents, synthetic input through Blitz's event driver, the render law and the engine's debug check after each step). `app --boink-spec FILE [--boink-check]`. Steps: click, fill (focus, select all and delete, a key per character), check, uncheck, press (a locator or `focused`; `Primary+` is Control, Command on macOS; `:code`, `:composing`, `:altgraph` as 3.2, read by the general option reader `Opts` of specsteps.rs), focus (the focus moves with no click, as the a11y Focus action), pointer-move, expect-text, -value, -visible (a non-empty box), -absent, -attr, -no-attr, -checked, -disabled, -focused, -count, -law, -calls (`last_calls`), -writes (ops applied since the step's action began), -blocks, -subs, wait; host steps with no locator are the harness's own verbs (size, scheme, motion, ime, screenshot, mark, delta, labels) |
| Desktop storage and picked files (ST1c) | The store and the file handles are `platforms/blitz/host/src/store.rs` (kinds 70 to 77 and 80 to 84, the web's answers; bytes (74, 75) are base64 text in the same maps, and a write of the local area answers after the file's atomic write, 8 when the disk is full: 83 on an unknown handle 4, a canceled task's 71, 72 and 82 status 2 with nothing written, any `num` but 0 the session area, 81 streamed with no bound). Spec mode is the cargo feature `spec`: the setup items `local-storage` and `session-storage` seed the store in memory (no file), `(file NAME TYPE TEXT)` is also a file `files` and `drop` pick. `files LOC "NAME"...` gives the named setup files handles and the `<input type=file>` LOC its `change` with the first one's line (`ID\tSIZE\tMIME\tNAME`; the input need not be visible, as Playwright's `setInputFiles`); `drop` runs the input's `drop` handlers first (6.17); a picked file's URL is `file://<spec>/NAME`. `expect-storage`, `expect-no-storage` read the local area, `expect-saved` the last save to NAME (a save is recorded, no dialog). `reload` starts the app again in the process (as macOS and native): the tasks end, the engine is torn down and started with the same flags in the same document, the handles go (their ids go on), the store, the saves and the clocks stay; the `expect-react` window starts at the new mount. `advance` also ticks the `every` subscriptions on the spec's clock (at the multiples of their period, as the web's test clock and native), so the stopwatch specs run with the same verdicts. Host mutants (`BOINK_SPEC_MUTANT`, spec host only; `kill_host_mutant` in scripts/spec-driver.sh): a set that writes nothing and a reload that keeps the engine (stopwatch `reload.scm` steps 5 and 7), a set of bytes (75) kept raw, not as base64 (`tests/spec/specs/stored_msgpack.scm`), `files` with no handle, a save not recorded and a SHA-1 digest for SHA-256 (`tests/blitz/specs/files.scm` steps 6, 12 and 7), a file input that does not show its files (`tests/blitz/specs/file_input.scm` step 11; `platforms/blitz/host/src/fileinput.rs`). Release: `nm` of the release host has no spec store symbol |
| Desktop locators | role: the AccessKit tree Blitz builds (`a11y::tree`), its role as an ARIA name and its accessible name, on an element with a box; label: `aria-label`, or a form field's accessible name (`<label>` for or around); text: the deepest elements whose whole text is T; test-id: `data-testid`; css: Blitz's `query_selector_all`. Every open window, the main one first |
| DVUI driver | `platforms/dvui/host/specsteps.zig` on the engine-only host (`script.zig`'s `Run`: the render law, the engine and tree checks, the inline expects after the mount and each event). `<app> --boink-spec FILE`. Steps: click, fill, submit and select-option fire the event at the element and at each ancestor with a handler, nearest first (the web host's bubbling, as `TestHost.dispatch`); check and uncheck fire `change` when the state differs; expect-text, -attr, -no-attr, -checked, -disabled, -count, -law, -calls, -writes (tree ops of the last event), -blocks, -subs (the tree's subscriptions), mark-node, expect-same-node (handle and generation). The store and picked files (ST1b, both DVUI drivers): the setup's `local-storage` and `session-storage` seed the task layer's store (`hostlib/store.zig`) before the start; `files` and `drop` give the setup's files handles (their bytes) and run the node's `picked` handler (`Dvui.on_picked`; else "files needs a node with on_picked"); `expect-storage`, `expect-no-storage` and `expect-saved` (a save is recorded under its suggested name, no dialog); `reload` cancels the tasks and runs them to their end, tears the engine down and starts it again with the same flags (the store, the task mode and the simulation's clock stay; the picked files go, their ids go on; the walk opens its DVUI window again) |
| DVUI locators | role: the role DVUI gives AccessKit for the node's kind (button, textbox, checkbox, switch, slider, combobox, tab, link, ...; the roles tests/dvui/a11y reads over AT-SPI) and the accessible name (`Dvui.a11y`, a `field`'s caption, else the text for the roles named by their content); label: the accessible name; text, test-id as on the desktop; css: DVUI's CSS selector engine (`css/selector.zig` over `style.TreeE`) with the HTML type aliases (`div` matches a `row`), so the counter's `css "div"` holds on DVUI (Q5: one spec, the CSS of the DVUI vocabulary) |
| Verdict lines | The drivers echo each step line before its ` # ` (`Emit.step`, so the lines equal the native and web runners'), and give the place after it in `fail N STEP # L:C: REASON`. Exit 0 passed, 1 a failed step, 2 a bad file, 3 a run whose end was not clean (live Roc allocations, nodes, tasks; a `FAIL` line after the verdict, so the gate fails too) |
| Test-only, 0 B in release | Desktop: cargo feature `spec`; `scripts/blitz.sh spec-host` builds it into `platforms/blitz/targets/spec/<rt>/` beside `spec.roc` (main.roc with that `inputs_dir`, gitignored), then the plain host again, as `dev-host`. DVUI: the root `main_spec.zig` declares `spec_steps`; `main.zig` enters the driver only under `@hasDecl(root, "spec_steps")`, so the release hosts never compile `specsteps.zig` |
| `expect-react` (17) | Desktop: the engine's counters (`engine::counts`, `engine::hole_counts`, cargo feature `spec`), `writes` the ops applied (`view::v().applied`), the task layer's `started`, `canceled`, `ended` and its live tasks (`tasks::counts`, `tasks::running`); `law` `view::law()`, `check` the debug check's report (`--boink-check`; `refused check` without it). DVUI: `E.Core.counts`, `snapshot` and `holeCounts`, `writes` the tree ops of every event (`script.OPS_DONE` and the current `tree.ops`), the task layer's `tasks.counters()`; `law` `Run.law`, `check` the engine's report and the tree checks. Both read the counters before each action step (`acts`, `Step.is_action`'s rule on the step words) only in a spec with a checkpoint, and print the `react` lines after the verdict line |
| Gates | `scripts/spec-driver.sh blitz|dvui` (`zig build spec-blitz`, `zig build spec-dvui`; ci steps spec-blitz after blitz-test-3 and spec-dvui after dvui-test-engine): every spec of `examples/*/specs`, `tests/spec/specs` and `tests/dvui/specs` (and `examples/dvui/*/specs`, the DVUI template apps) through `emit --driver`, each app built once on the spec host, an app with `.boink` templates by boink (desktop: `--replace-dep ./platforms/web/main.roc ./platforms/blitz/spec.roc`; DVUI: `zig cc` with the spec host object), 60 s per spec, lines diffed with `scripts/spec-verdict.sh`. Then the mutant: the counter's app without its +1 must fail the counter spec (killed at `expect-writes 1`: got 0) |
| Specs | `examples/counter_l3/specs/counter.scm` passes on all four runners with the same lines. `tests/spec/specs/fields.scm` (fill, press, focus, visibility, attributes on spec_page.roc) passes on native, web and desktop; DVUI refuses it. `tests/dvui/specs/spec_controls.scm` (fill, check, select-option, marks, label, role, text and css locators on `tests/dvui/apps/spec_controls.roc`) passes on DVUI; the html runners have no app of its vocabulary (the desktop refuses it; the native and web gates do not take `tests/dvui/specs`) |
| Not yet (SP4) | Moved on by SP3b: see 6.3 for what the drivers read now and what is still refused |

### 6.3 Built (SP3b): every `.txt` line has a target

SP3b makes the desktop and DVUI drivers run every step the old `.txt` suites use (tests/parity: 57 files, tests/dvui: 61, tests/blitz: 114; about 150 verbs), so SP4's converter has a target for each line. The rule: a verb whose meaning two runners share is a spec step; a verb that only the host's own harness has (its internals: `expect running`, `expect tween`, `expect styles`, `route`, `ws`, ...) is a **host line** in an `only` block.

| Part | What it does |
|---|---|
| `(host VERB ARG...)` | `Host({ words, nth })`: one line of the host's own script vocabulary, in `(only blitz ...)`, `(only dvui ...)` or `(only blitz dvui ...)` (the task layer's verbs are the same on both). A bare word, a string, a number or a boolean is one word; a bare `@K` is the line's pick. The canonical line quotes every word and gives the pick bare (`host "toggle" "#x" @2`), so the drivers' tokenizers see the old line; the desktop driver runs it with the harness's `Run::step` (which passes the task layer's verbs to `tasks::command`), the DVUI driver with `script.Run.step`. Native and the web refuse it ("a host step of another runner"). `(until MS (host expect ...))` is the old `until MS expect ...`, run by the driver's own `until` (its probes; a task-layer failure stays, so it is not repeated as a step) |
| `Step.host_typed` | A host line whose verb has a spec step with the same meaning on every driver that has the verb is a parse error naming that step: `host expect has a spec step: write (expect-text ...)`. The map below is that list |
| Setup | `(seed N)`: the task layer's simulation with seed N from the start (the old `sim [N]`, always the first line; `BOINK_SIM_SEED` still wins). Without a seed the desktop task layer is real (the harness's mode) and the DVUI one records (the script driver's mode); a first step `(only blitz dvui (host real))` makes both real alike (the old `real` line). `(file NAME TYPE TEXT)`: a file of the simulated file system (the old `file PATH "text"`; the type is not used). `initial-location` is the start route on both (the flags become `URL\n0\nARGS`; DV3 on DVUI) |
| Desktop steps added | `advance` (the simulation's clock when seeded, then the animation clock and its frames, as the harness's `advance`), `until` (any check, with the harness's loop: real time, frames of 16 ms while a `frame` subscription is mounted), `expect-tasks` (`view::task_nodes`, "name key" as `TestHost.tasks`), `expect-document-title` (the main window's title), and the host steps with a locator: `wheel`, `drag` (fractions of the box; a move to the start, a press, four moves, a release), `expect-rect` (to 0.5 px), `bench wheel`. `select-option LOC "VALUE"` (DF1) goes through the window's own list, as a user: a click on the select's box opens the list (`platforms/blitz/host/src/select.rs`), and a click on the row whose option has the value VALUE, else the label VALUE, chooses it; two clicks at most, and the step fails when the element is not a select, the list does not open, no row has the option, its option is disabled, or the list is still open after the second click |
| DVUI steps added | `advance` (the simulation's clock; without a seed nothing moves), `wait`, `until` (real mode; any check, 10 ms of the loop between tries), `expect-tasks`, `press` (Enter: the engine driver's `key enter`; the other keys need the DVUI walk) |
| Refused for good | Navigation (`navigate`, `back`, `forward`, `expect-current-location`, `initial-location`) and ports (`emit-port`, `answer-port`, `expect-port-sent`): the desktop and DVUI platforms have neither (`Ctx.say!` drops them). `(host dvui ...)` on DVUI: a step of the walk |
| Refused for now | `stub-http`, `stub-http-reject`, `run-effect`, `expect-pending-effects`, `tick-interval`: the task layers answer a request by its route and run timers on their clock; a request held until `run-effect` needs a held wait in `tasks.rs` and `tasks.zig`. No `.txt` line needs it (they use `route`). On DVUI and Blitz the first `host route` line for a method and URL wins, so a second answer for the same request needs another URL. Desktop: `submit`, `pointer-down`, `mark-node`, `expect-same-node`, `expect-allocs`, dev mode; DVUI: the pointer steps, `expect-value`, `-visible`, `-absent`, `-subs`, `-allocs`, dev mode and the window steps. Each old verb of these has a host line. `focus`, `blur` and `expect-focused` run on every runner (Blitz and DVUI since FS1, macOS since M6 and M7) (`tests/spec/specs/focus.scm`) |
| `\r` | The tokenizers of both drivers decode `\r` in the spec host only (`#[cfg(feature = "spec")]` in `script::tokenize`; `@hasDecl(root, "spec_steps")` in `script.zig`), so the release hosts keep their bytes; the `.txt` scripts never had it |
| Specs | `tests/spec/specs/timers.scm` (all four runners, the same 7 lines: a click, `ctx.after!(500)`, `advance 499` then `1`; seed and file in the setup), `tests/dvui/specs/tasks.scm` (desktop and DVUI, 12 lines: `expect-tasks`, host lines of the task layer, `expect file` with a `\r`, `advance` in the simulation), `tests/dvui/specs/real.scm` (desktop and DVUI: `(host real)`, `until` with a spec check and a host check, `wait`), `tests/blitz/specs/pointer.scm` (desktop: `expect-rect`, `drag`, `wheel`, `bench wheel`, `expect-document-title` on `tests/blitz/specs/pointer.roc`). The apps: `tests/spec/timers.roc`, `tests/dvui/apps/spec_timers.roc`. `scripts/spec-driver.sh` also takes `tests/blitz/specs` and kills two mutants per driver: the counter without its +1, the timers app with a timer of 5 s |

The map of the old verbs (BOINK_SPECS 7, for SP4's converter; S = the suites, P parity, V tests/dvui, D tests/blitz):

| Old line | Spec step | S |
|---|---|---|
| `args "..."` (first line) | `(setup (args "..."))` | V D |
| `sim [N]`, `real` (first line) | `(setup (seed N))`; `(only blitz dvui (host real))` | V D |
| `file PATH "text"` before the first event | `(setup (file PATH "text/plain" "text"))`; later: `(host file ...)` | V D |
| `click SEL [@n]`, `click text "T"` | `(click (css SEL :nth n))`, `(click (text "T"))` | P V D |
| `key K [N]` | `(press "K")` (the focused element), N times, the modifiers and key names in the spec's chord spelling (`ctrl+a` is `"Control+a"`, `tab` is `"Tab"`, `down` is `"ArrowDown"`); on the DVUI engine driver Enter only, as its `key enter`; on the DVUI walk every key (6.4) | P V D |
| `hover SEL` | `(pointer-move (css SEL))` on the desktop and the DVUI walk (`host hover` is an error naming it, SP3c) | V D |
| `type SEL "t"`, `toggle`, `submit`, `focus`, `fire`, `pick`, `slide`, `dblclick`, `pointer`, `keydown`, `keyup`, `paste`, `scroll`, `drop`, `write`, `compose`, `click_at`, `mark`, `repeat`, `close`, `quit`, `resize`, `window_focus` | host lines: their meanings differ from the spec steps of the same name (old `type` appends at the caret after a click; `fill` replaces; old `focus` clicks) | P V D |
| `expect text/value/checked/attr/noattr/count/focus/visible/law/calls/blocks/subs` | `expect-text`, `-value`, `-checked`, `-attr`, `-no-attr`, `-count`, `-focused`, `-visible`, `-law`, `-calls`, `-blocks`, `-subs` | P V D |
| `expect rect SEL X Y W H`, `wheel SEL DY` (desktop), `drag SEL FX FY TX TY` (desktop), `bench wheel SEL DY N` | `expect-rect`, `wheel`, `drag`, `bench` in `(only blitz ...)` | P D |
| `expect title "t"` (desktop) | `expect-document-title` | D |
| `expect tasks "k"...` | `expect-tasks` | V D |
| `expect delta`, `size`, `ime`, `labels`, `screenshot`, `scheme`, `motion` (desktop) | `delta`, `size`, `ime`, `labels`, `screenshot`, `scheme`, `motion` in `(only blitz ...)` | P D |
| `advance MS`, `wait MS` | `advance`, `wait` | P V D |
| `until MS expect X` | `(until MS (expect-X ...))`, or `(until MS (host expect X ...))` for a host check | P V D |
| `web: STEP` (parity) | `(only web STEP)` | P |
| `dvui STEP` | `(only dvui-walk STEP')`: the line's spec step, or `(host ...)` for a walk verb (6.4); `(host dvui ...)` is an error naming this form | V |
| `expect focused SEL`, `scheme` (DVUI) | `expect-focused`; `scheme` in `(only dvui-walk ...)` (6.4) | V |
| every other `expect ...` (`css`, `animating`, `animations`, `keyframes`, `frames`, `scroll`, `entry`, `texts`, `model`, `dom`, `running`, `sent`, `conns`, `abandoned`, `started`, `task_log`, `tween`, `styles`, `rects`, `shown`, ...), `route`, `ws`, `process`, `chooser`, `clipboard`, `max_tasks`, `allocs`, `exit-heap`, `dev save`, `dev error`, `bench N`, `checks`, `cascade`, `css_stats`, `idle`, `frames`, `decor` | host lines | P V D |

Open: a held request (`run-effect` on the task layers); dev mode on the spec host (the dev host is another cargo feature). The typed parity checks (`expect css`, `animating`, ...) are spec steps since SP3e (6.5), so the parity scripts run on the web as specs.

### 6.4 Built (SP3c): the spec driver on the DVUI walk

The DVUI walk (`dvui-test-walk`: `main_dvui.zig` on DVUI's testing backend, real widgets with synthetic pointer, key and text events, no window) is a fifth runner, `dvui-walk`. It is the same driver as `dvui` (`specsteps.zig`, the same step lines, locators and verdict lines), built on the walk host: the root `main_walk_spec.zig` declares `use_dvui` and `spec_steps`. So the old DVUI scripts' model holds: a plain line runs on both DVUI drivers, a `dvui` line on the walk only.

| Part | What it does |
|---|---|
| Runner | `Step.Host` gains `DvuiWalk` (`dvui-walk` in `only` and `--host`); its app is the dvui one (`Step.view_of`). `only` names hosts exactly: `(only dvui dvui-walk ...)` for both DVUI drivers, `(only dvui-walk ...)` for the walk (the old `dvui STEP`) |
| Steps | `Step.dvui_walk_runs`: the engine driver's steps, `focus` (DVUI's focus moves with no click, as AccessKit's Focus action: `dvui.focusWidget`), `blur` (DVUI's focus goes to no widget) and `expect-focused` (the widget has DVUI's focus) through DVUI, then `pointer-move` (the walk's `hover`), `expect-visible` (walked in the last frame, a visible non-empty box), `press` with every key (Playwright's names to `dvui.enums.Key`: Enter, Tab, Escape, Backspace, Delete, Home, End, PageUp/Down, the arrows, Space, F1 to F25, letters, digits; an upper-case letter is Shift; a printable key with no Control, Alt or Meta also types its text, as a keyboard's text event follows the key) and `scheme` (in `only`), and since EV8 the pointer steps with their options (`click`, `pointer-move`, `pointer-down`, `pointer-up`, `pointer-cancel`, `context-click`, `long-press`, `wheel`: a press at the element's centre with no move of the pointer, a finger as DVUI's touch, a pen through the host's pen state; `pointer-cancel` cancels every pointer where it is, as a window losing the OS focus) and the host verb `stroke SEL X0 Y0 X1 Y1 N` (a press, N moves in one frame, a release). `motion` stays a host line on DVUI (its meaning differs: the headless player's reduced motion on the engine, widgets 3's in the walk) |
| Actions through DVUI | On the walk every action is the script verb's own code on the node the locator found (`script.Dv.spec`; the verbs `click`, `toggle`, `type`, `submit`, `pick` share it, `clickFor`, `typeOver`, `submitAt`, `pickKey`): `click` is a click at the widget's center, and when the node or an ancestor has a click handler DVUI must run a click on one of them; `fill` is the focus, select all, the text over it; `check`/`uncheck` a click that must run `change` when the state differs; `select-option` opens the select and clicks the option whose key is the value; `submit` is Enter in the element (it needs its own submit handler). Frames run until DVUI settles; then the tasks the step started or woke run (with `(seed N)`, the simulation's turns, as the window loop runs its turns after a frame's handlers) and DVUI walks what they wrote, round after round until a round of tasks leaves the tree clean (at most 100 rounds, else the step fails: `the tasks still write after 100 rounds`; WK1); the checks of the script driver after each (the render law, the engine and tree checks, a clean tree) |
| `advance MS` | With `(seed N)` the simulation's clock MS ms; DVUI's MS / 100 frames of 100 ms (the walk's `advance`); a rest under 100 ms moves the simulation's clock only and DVUI settles with the plays' clock held. So `timers.scm` (`advance 499`, `advance 1`) gives the native lines |
| Host lines | `(host VERB ...)` on the walk is a line of the walk's script vocabulary: the DVUI-only verbs of `script.zig` (`slide`, `pick`, `write`, `compose`, `click_at`, `press`/`context`/`hover` on a selector, `drag`, `scroll`, `wheel`, `drop`, `bench`, `frames`, `expect rects`/`styles`/`restyled`/`restyles`/`layouts`/`shown`/`culled`/`offset`/`dispatched`/`edit`/`splices`/`tween`/`bench_work`, `cascade`, ...) and the window suite verbs of widgets 3 (`resize`, `window_focus`, `quit`, `range`, `expect transitions`). `expect bench_work` (WR1; `tween-walk.scm`: 100 playing tweens against 100 still ones) compares two benches by counts, not by time: the last bench's work per frame (nodes walked, records dispatched, tree ops, hole calls, updates, layout runs, nodes laid out, measures, restyles) equals the bench before's, in every build; the bench lines print the average, fastest and worst frame times for reading (the wall-time ratio it replaces, `expect walk_ratio`, failed under load). The real window's steps (`screenshot`, `idle`, `close`, the window `focus` of `dvui-test-window`) stay refused by the script driver: they need the SDL3 window host |
| Output | What the script driver prints beside a step (a host line's report, the walk's stats at the start and end) goes to standard error on both DVUI drivers, so standard output holds the verdict lines only |
| Test-only, 0 B in release | `script.Dv` is `pub` and its `spec` namespace is referenced only by `specsteps.zig`, which only the spec roots compile; the release hosts (`main.zig`, `main_dvui.zig` on SDL3) take the stub `Dv` (`use_dvui` is false) and do not compile it |
| `expect-react` (17) | The engine driver's counters and checks (6.2), read the same way: the engine counts every call of every frame of the window, so a frame that refreshes shows in the walk's own column of the record (`NAME.react`, 17.5) |
| Gate | `zig build spec-dvui-walk -Ddvui` (ci steps `spec-dvui-walk-1` to `-3` and `spec-dvui-walk-mutants`, after `dvui-test-walk`): `scripts/spec-driver.sh dvui-walk` with the walk spec host library, every spec as on the other drivers (goldens `NAME.dvui-walk.verdict` while the walk refuses a spec), then three mutants: the counter without +1, the timer of 5 s, and the walk app's key handler logging another key |
| Specs | `tests/dvui/specs/walk.scm` (walk only: focus, keys, Tab, a key no widget takes, pointer-move, expect-visible, scheme, a host `slide`, on `tests/dvui/apps/spec_walk.roc`); `counter`, `timers`, `spec_controls`, `tasks` and `real` (whose `only` blocks now name `dvui-walk` too) pass on the walk with the lines of the other runners |

### 6.5 Built (SP3e): typed parity checks

The parity scripts (tests/parity, 57 files) use these checks no spec step has: `expect css SEL PROP "V"` (587 lines: `getComputedStyle`; the desktop harness's resolved style), `expect animating true|false` (129: any animation or frame callback pending), `expect animations SEL N [subtree]` (22: `getAnimations().length`), `expect keyframes N` (11: built-in specs the host registered), `expect frames N` (8: frame callbacks run), `expect entry SEL "E"` (6: one entry of a `, `-joined log; the design said web only, but the desktop harness has it too), `expect scroll viewport X Y` (2), and the actions and setup `size W H` (57), `motion` (19), `scheme` (5), `wheel` (1), `web: resub` (1). `expect rect` (78) is `expect-rect`. They are built only by `tests/e2e/parity.mjs` on the web and by the desktop harness.

| Part | What it does |
|---|---|
| Steps | `(expect-css LOC PROP "V")`, `(expect-animating BOOL)`, `(expect-animations LOC N [subtree])`, `(expect-keyframes N)`, `(expect-frames N)`, `(expect-scroll X Y)` (the viewport's offsets, to 0.5 px) and `(expect-entry LOC "E")`: core steps, so a parity spec runs unchanged on the web and the desktop. `size`, `scheme`, `motion`, `wheel` and `expect-rect` are core steps too now (they were host steps, desktop only): the web runs them. `Step.rendered` names the steps that need a rendered page; native refuses them ("TestHost has no layout, style or animation clock"), DVUI refuses the CSS checks ("DVUI has no CSS animations or computed style; the walk's animation checks are host lines") and the rest as before ("does not read it yet"). `host_typed` names the typed step for a host line `expect css`, `animating`, `animations`, `keyframes`, `frames`, `entry` and `expect scroll viewport` (`expect scroll SEL` of an element stays a host line) |
| Test clock (`platforms/web/www/test-clock.js`) | The parity clock of `parity.mjs` folded into the test clock of 6.1, so one script and one `advance` move intervals, animations and frames (the design had a second script beside it; one clock keeps their times equal). Every animation (CSS animation, CSS transition, Web Animation) is paused when the clock first sees it (`testClock.sync()`) and seeked to (clock time - its start) at an `advance`, finished past its end; `requestAnimationFrame` is the clock's (callbacks run once per `advance`, after the seek, with the clock's time); `testClock.frames`, `testClock.animating()`; `follow(ms)`/`followStep()` for `until`. Still test-only: `serve.mjs` serves it only to a page URL with `manual-time`, so `runtime.js` and every release page pay 0 B. `parity.mjs`'s event log was not moved (no check reads it; it only printed it on a failure) |
| Web runner | Opens each app with `?manual-time&bare`: `bare` makes `serve.mjs` serve the shared page without its style (as the desktop window, and `parity.mjs`'s own page; an app's own page kept its style until SP4a, 6.7). Since SP5a (6.11) only a spec with `(setup (bare))` gets `&bare`; the parity specs have it. After each action step, `advance` included, the runner calls `testClock.sync()` and then `testClock.settle()` (two of the browser's own frames, so the animation events of a seek or a finish have been sent; `parity.mjs` waited three frames after each step). `expect-css`, `-animations`, `-rect` and `wheel` run one script on the located element: for a CSS locator page JavaScript finds it (`Missing.on_css!`, `querySelectorAll` under `#app`, as Playwright's `#app >> css=`), because `Missing.on!`'s `data-spec-at` numbers are on the page across a Playwright round trip, and an animation event that updates the app then breaks its render law (found on `anim_clock`; the 6.1 note "only between two updates" does not hold once animations send events); other locators still go through `Missing.on!`; `expect-animating`, `-frames` read the clock, `expect-keyframes` `app.keyframes()`, `expect-entry` the element's text. `expect-scroll` waits for the offsets up to 5 s, as a claim (a smooth scroll and a wheel move them in real time). `until` moves the clock between tries as the desktop harness's `until` moves its animation clock: frames of 16 ms while a frame callback is pending, else with the real time, at most MS (without the clock: every 50 ms, as before). A spec that ran `size`, `scheme` or `motion` leaves the next spec Playwright's defaults again (1280 x 720, light, no-preference) |
| `Missing.call!` | roc-playwright 0.15.1 has no `setViewportSize`, `emulateMedia` or `mouse.wheel`, and page JavaScript cannot do them. `Missing.call!` writes one call of the Playwright protocol (Page `setViewportSize`, `emulateMedia`, `mouseWheel`) on the driver pipe the page value carries (its `page_guid` and `write_stdin!`), with its own id (7001), and reads no answer: roc-playwright's next read passes over an answer that is not its own id, as over an event. Each caller then waits in the page for the effect (`innerWidth`/`innerHeight`, `matchMedia(...).matches`, a counted `wheel` event and resting offsets), which also reports a call the driver refused. `size W H SCALE` with a scale other than 1 fails on the web (a context option) |
| Desktop driver | Each typed check is the harness check of the same meaning (`resolved_style_value` with the harness's six-digit rule, `is_animating() || frames_mounted()`, `get_animations`, `keyframes()`, `frame_fires`, `viewport_scroll`, the `, ` entry split) on the element a spec locator names (`specsteps.rs`); they joined `Step.blitz_runs` |
| Specs | `tests/parity/specs/`: `frame_tween`, `builtin_always`, `builtin_once`, `flip_remove`, `anim_clock`, `anim_timing` (the `.txt` scripts of the same names, line for line), each on its `*_web.roc` app; one `.verdict` golden each, equal on the web and the desktop; DVUI and the walk refuse them (no app of their vocabulary: `NAME.dvui.verdict`, `NAME.dvui-walk.verdict`). The native gate does not take `tests/parity/specs` |
| Gates and mutants | `spec-web` and `spec-blitz` take `tests/parity/specs`. One app mutant per family (`scripts/spec-parity-mutants.txt`: a box half as wide, items 1 px wider, a tenth built-in spec, a taller page, another log format), each killed at its typed check (`expect-css`, `-rect`, `-keyframes`, `-scroll`, `-entry`) on both runners, and KB1's key subscription that does not prevent Enter and Space (`file_keys.scm`, at `expect-text`) (the web gate builds the mutant wasm and serves it from a second `serve.mjs` whose tree links the real one's files). The web gate also kills the test clock without its seek (at `expect-css`), its frame count (`expect-frames`) and its pending frames (`expect-animating`), served the same way, and `Missing.call!` sending nothing (at `size`) |
| Left for SP4 | `resub` (one script, `media_renew`; this row said `media_change`) stays a `parity.mjs` step; `parity.mjs` and `parity-web` go when SP4 converts tests/parity; `wait` in the nest scripts is real time then `advance` on both (unchanged). Done by SP4a (6.7) |

The design, as written before SP3e:

| Part | Design |
|---|---|
| Steps | `(expect-css LOC PROP "V")`, `(expect-animating BOOL)`, `(expect-animations LOC N [subtree])`, `(expect-keyframes N)`, `(expect-frames N)`, `(expect-scroll X Y)`: core steps, so a parity spec runs unchanged on the web and the desktop; `expect entry` is `(only web (expect-entry LOC "E"))` (a check of a web-only log format), `resub` a web host step. `size`, `motion`, `scheme`, `expect-rect`, `wheel` stop being desktop-only: the web runs them |
| Web runner | The parity clock moves from `parity.mjs` into a test-only page script beside `test-clock.js` (`?manual-time`, 0 B in `runtime.js`): every Web Animation paused when first seen and seeked to (virtual time - its start), finished past its end; `requestAnimationFrame` queued and run once per `advance` with the virtual time; the event log. `advance MS` moves it with the interval clock. The new checks are one `evaluate!` each on that script (`__a3w.animating()`, `count(sel, subtree)`, `frames`, `app.keyframes()`, `getComputedStyle`), with the `Missing.on!` element numbering for a locator. `size` is the viewport (roc-playwright has no `setViewportSize`: a `Missing.roc` gap, as `emulateMedia` for `scheme` and `motion`; parity.mjs sets them per context, 200 x 300, light, no-preference) |
| Desktop driver | Each typed check maps to the harness check of the same meaning (`expect css`, `animating`, `animations`, `keyframes`, `frames`, `scroll`), which `(host ...)` reaches today; the typed steps join `Step.blitz_runs` and `host_typed` names them |
| DVUI | Refused (no CSS animations, no computed style); the DVUI walk has its own animation checks (`expect tween`, `expect transitions`) as host lines |
| Goldens | The parity `.expected` files become each spec's `.verdict` lines, equal on the web and the desktop; `parity.mjs` and `parity-web` go in SP4 |
| Size | About two days: the clock script and its gate, roc-playwright gaps through `Missing.roc` (viewport, media), seven typed steps on two runners, a mutant per runner. SP3c built (a) and left this for a follow-up row (SP3e) before SP4 converts tests/parity |

### 6.6 Built (DP0): a page of an external server

The deploy tests (BOINK_CONSOLIDATE DP2, DP3; `.tmp/design/ssr.md` decision Q6) are `.scm` specs on the web runner against a page that a server outside the repo's tools sends (a basic-webserver app), not serve.mjs's `/NAME/` page of an app built for the run.

| Part | What it does |
|---|---|
| Base URL | `web [--base URL] FILE.scm...`: URL is the run's base (a trailing `/` dropped), else `$JOY_E2E_URL` as before. A spec without `page` opens `BASE/NAME/?manual-time` as in 6.1 (`&bare` with `(bare)`, 6.11) |
| `(setup (page "/PATH"))` | The web runner opens BASE + PATH as the server sends it: no `manual-time` and no `bare`, so no test clock, and the URL is kept (no `history.replaceState` unless the spec has an `initial-location`). It needs no `app`. The wait for the mount is as in 6.1 (`app.stats`, which the release host has too) |
| No test clock | `Step.page_refusal`: on web, a spec with `page` and a step that needs the clock (`advance`, `tick-interval`, `expect-animating`, `expect-frames`, also inside `until`) is refused with `error L:C: STEP does not run on web: it needs the test clock, which a served page (page ...) has not (serve.mjs gives it only to its /NAME/ pages)`, the refusal pattern of 3.4 (a `NAME.web.verdict` golden if a spec wants it). `until` without the clock tries every 50 ms of real time, as in 6.1. A step of the HTTP stubs (6.22) is refused there the same way: `STEP does not run on web: it needs the HTTP stubs, which a served page (page ...) has not` |
| `(expect-status URL N)` | The status of a GET of URL (100 to 999) |
| `(expect-header URL NAME "V")` | The value of header NAME (a bare word or a string; matched in any case), exactly V; a header sent more than once is its values joined with `, `. A missing header fails with "the response has no NAME header" |
| `(expect-body-has URL "T")`, `(expect-body-lacks URL "T")` | The body (bytes as UTF-8, lossy) contains T, or does not; T must not be empty |
| URL | A path on the base (`/...`) or a whole `http://` or `https://` URL. The response is raw: basic-cli's `Http.send!` from the runner, outside the browser (no cache, no cookies, no redirect followed: `(expect-status "/hydrate" 301)`), 5 s at most, one GET per step. Names: `expect-` and the part of the response, as `expect-attr`; `-has`/`-lacks` because a body is checked for a part, not equal to a text |
| `(expect-hydrated)` | `app.hydration.hydrated` is `true`, and the elements under `#app` are, one by one and in order, the elements in `window.serverNodes`: the server's nodes, which a test hook keeps before the runtime starts (a page script of the check flavor, as `examples/hydrate_l3/www/index.html`; DP2's shell writes it in its check flavor only, so release pages pay 0 B). A page without the hook fails with "the page keeps no server nodes". A check of the page after its mount: an action that adds or moves elements changes the answer |
| `(expect-adopted)` | `app.hydration.hydrated` is `true` (the runtime adopted the server's nodes), with no test hook read: the check of a release page, which keeps no server nodes (DP2: `examples/ssr/specs`, run by `scripts/e2e-deploy.sh` on the release flavor too). Weaker than `expect-hydrated`, which a check-flavor page should use |
| `(setup (hosts HOST...))` | The only runners that run the spec (the host names of `only`). Every other runner prints one line, `skip "NAME" only HOST...` (`Emit.skip`), reads no step and passes: `Native.run`, `Native.run!`, the web runner, and `Emit.driver` (so the desktop, DVUI and walk drivers get it as their verdict); `platforms/spec/run.sh` gets the line from `tests/spec/emit.roc` for a spec with no html app. `scripts/spec-verdict.sh` takes that one line with no golden, only from a runner the line does not name. `page` and `hosts` are not in a driver's lines |
| Refusals | The served-page checks (`Step.served`) are refused off the web: "a check of a served page (an HTTP response, hydration); the web runner reads it", for a spec without `hosts web` |
| Specs | `examples/hydrate_l3/specs/hydrate.scm` (web only): the page, its status, content-type, an escaped text in the body and no raw one, no test clock, a 301 with its `Location`, a 404, the wasm's content-type, `expect-hydrated`, a click and a fill on adopted nodes, the render law. Three failing specs keep a golden each, to kill the runner mutants: `hydrate_header` (a header of another value), `hydrate_moved` (`#reverse` moves the items: hydrated stays true, the nodes are out of order), `hydrate_lacks` (lacks of a text the page has) |
| Held boot | A served page whose URL has `hold` (serve.mjs) starts its runtime only at the spec's `release-boot`, so the steps before it act on the server's nodes: 6.18 |
| Gate | `scripts/spec-web.sh --build` (`spec-web-build`) builds `examples/hydrate_l3` and its static render (`scripts/prerender.mjs`, the page render with the region markers, `render_page` of the check host), and `spec-web` runs the four served specs on the runner of that build, with serve.mjs as the external server: the URL only through `--base` (`JOY_E2E_URL` points nowhere). The mutants (these three, the SP2 and SP3e ones) run in their own step, `scripts/spec-web.sh --mutants` (`zig build spec-web-mutants`, ci step `spec-web-mutants`), so `spec-web` (`--no-mutant`) and it each stay well under the 600 s cap of a ci job. Mutants, each killed at the failing step of its spec: the header step that ignores the value, the hydration step that reads only `app.hydration`, the lacks step that always passes. The native and driver gates (`spec-native`, `spec-blitz`, `spec-dvui`, `spec-dvui-walk`) take `examples/hydrate_l3/specs` and get the skip lines |
| Not `Missing.roc` | The response steps use basic-cli's `Http.send!` (the app header adds `http`, the HTTP types basic-cli pins), the hydration step `evaluate!`: no Playwright call is missing |

### 6.7 Built (SP4a): tests/parity as specs

Every tests/parity script is a spec in `tests/parity/specs/`; `tests/e2e/parity.mjs`, `scripts/parity-web.sh`, the ci step `parity-web`, the `.txt` and `.expected` files and the `parity/` entries of `scripts/blitz.sh`'s `UI` list are gone.

| Part | What it does |
|---|---|
| Converter | `scripts/spec-from-txt.py parity TXT APP OUT [--name NAME] [--hosts HOST...]`: one old script as a spec, line for line, its comments kept (the header's before the first step); the 6.3 map; a verb outside it is an error with its line, so no line is dropped. `web: STEP` is `(only web STEP)`; `type SEL "t"` is `fill` (parity.mjs typed into an empty field); `key K` is `(press "K")`. SP4b and SP4c add a mode per suite (6.8, 6.9) |
| Specs | 59 specs: the 6 of SP3e and 51 converted, plus `todos_flip` twice (`todos_flip` on examples/todomvc_l3, `todos_flip_tpl` on examples/todomvc, as parity-web ran it) and `media_renew` in two (`media_renew` on both runners; `media_resub`, web only, with the web-only tail). Each names its runners, `(hosts web blitz)` (`hosts web` for the todos and `media_resub`, which ran on the web only), so the DVUI drivers print a skip line and the SP3e `NAME.dvui.verdict` and `NAME.dvui-walk.verdict` goldens are gone. One `NAME.verdict` each, equal on both runners. The desktop runs each family's web app (`--replace-dep`); the `*_desktop.roc` copies the harness alone used are gone (anim_blitz.roc stays: the animation window check of scripts/blitz.sh builds it) |
| Web host lines | `(only web (host resub))`: `Step.web_host` names the host lines the web runner reads (only `resub`); any other host line stays refused on the web. `resub` is parity.mjs's hook, moved into the test-only `platforms/web/www/test-resub.js` (a copy of the wasm exports that keeps the scheme subscription's last fire, then one update with an UNSUB and a SUB of its id twice through `app.devApply`); `serve.mjs` serves it only to a page URL with `resub`, which the web runner adds for a spec that has the line. 0 B in `runtime.js` and the release pages. Row TR1 adds `(host template MARKUP REFS WANT)`: the test-only `platforms/web/www/test-template.js` (served to a page URL with `template`) sends a TEMPLATE op with MARKUP and the ref paths REFS (`0.1 0.2.0`), a CLONE at the end of `#app` and a TEXT op `@R` for each ref through `app.devApply`, and WANT is its dump of the clone or `error: MESSAGE` (tests/spec/specs/template_reader.scm). It also wraps the exports at `WebAssembly.instantiate`, so do not put it in a spec with `resub` or a port step. A run makes at most 1000 elements (its step limit) |
| `bare` | Now also drops an app's own page's stylesheets (`<link rel="stylesheet">`, `<style>`), not only the shared page's style: parity.mjs ran `todos_flip` on a page with none, and with examples/todomvc_l3's `style.css` an add moves the rows (two FLIP animations where the script checks `expect-animating false`). No other web spec had an app page of its own. Since SP5a (6.11) the runner adds `bare` only for a spec with `(setup (bare))` |
| Lost on purpose | The desktop harness's `.expected` logs of these scripts (each step's event trace and the exit line `blocks N`) are not verdict lines; the spec's checks and the driver's clean-end check (exit 3) stay. The Windows bundle of `blitz.sh` no longer carries the parity scripts (they were in `UI`) |
| Gates | `spec-web` (now also after `zig build boink`, for the template TodoMVC) and `spec-blitz` take `tests/parity/specs`; the SP3e mutants are unchanged in `spec-web-mutants` and `spec-blitz`, and `spec-web-mutants` adds one: `test-resub.js` without its `devApply` replay (killed at `media_resub`'s `expect-text`). A spec the web runner prints no lines for (a parse error has no `test` line) fails `spec-web` (before, BLESS wrote it an empty golden) |

### 6.8 Built (SP4b): the tests/dvui scripts as specs

The DVUI app scripts (tests/dvui/scripts, 23) and the real host's scripts (tests/dvui/real, 7) are specs beside the apps' other test files; their `.txt` files are gone, and `dvui-test-engine` and `dvui-test-walk` no longer run app scripts.

| Part | What it does |
|---|---|
| Converter | `scripts/spec-from-txt.py dvui TXT APP OUT [--hosts ...]` (the 6.3 map, script.zig's tokenizer: escapes, `@n` anywhere on the line, `#` and a space a trailing comment): `args`, `sim [N]`, `file` before the first step are setup items; `dvui STEP` is `(only dvui-walk STEP)`; `type SEL "t"` is `fill` (both DVUI drivers' `type` replaces the entry's text, as `fill`); `key K` is `(press "K")` in the chord names (`tab` `"Tab"`, `shift+tab` `"Shift+Tab"`, `ctrl+s` `"Control+s"`, `f5` `"F5"`); `click`/`type`/`hover` with `text "T"` or `name "N"` take the text and label locators, else `(css SEL)`, `@n` its `:nth n`; `expect text/count/attr/checked/focused/law/calls/blocks/tasks` the spec checks (`expect attr ... "<none>"` is `expect-no-attr`); every other verb a host line, grouped into one `only` block of the spec's hosts per run of host lines (the parser wants a host line in `only`), a golden path made a path from the repo root |
| Specs | `tests/dvui/scripts/NAME.scm` and `NAME.verdict`: the 8 scripts both drivers ran (counter as `counter_dvui.scm`: `examples/counter_l3/specs/counter.scm` has the name, and the gate keys lines and goldens by file name, which it now checks; todos, signup, lists, gates, pages, tween, tween_flip) with `(hosts dvui dvui-walk)`, the 15 the walk alone ran with `(hosts dvui-walk)`. `tests/dvui/real/NAME.scm` (dashboard, search, uploads, checks, signup, chat, ticker) with `(hosts dvui)`; `args` keeps run.sh's placeholders (`@BASE@`, `@WSBASE@`) |
| Gates | `spec-dvui` and `spec-dvui-walk` take `tests/dvui/scripts`, and build and run every spec at `--opt speed` and `dev` (the old steps' matrix; the desktop stays at dev). The walk also runs the old walk's variants (`VARIANTS` in `scripts/spec-driver.sh`): every spec with `BOINK_LAYOUT=dvui` (DVUI's layout for its deprecation period, rect goldens under `tests/dvui/goldens/dvui/`), layout and windows with `BOINK_SCALE=2` at speed, todos-look on `tests/dvui/apps/todos_css.roc` and with `BOINK_CSS_FULL=1`. A walk run has 120 s. `SPECS="A.scm ..."` runs only those (no mutant). `dvui-test-real`'s `run.sh` emits the real specs' lines (`tests/spec/emit.roc --driver`), puts the server URLs in, runs them on the spec host (`main_spec.zig`; the `--run` programs stay on the release host) and compares with `NAME.verdict`; the abort counts and Close codes between the runs are unchanged |
| Driver | Host-line files are paths from the directory the driver runs in (the repo root), not from the lines file's directory (a gate work directory). The end of a run also fails (exit 3) on IO threads or fds left after a real run (`script.exitIoCheck`, the old `--script` end) and on a `checks` with no step after it. On the walk, the plays' clock is held across every step but `advance`, `until` and host lines (`Dv.spec.hold`, as the script verbs hold it), so a click does not move a play |
| Goldens | One `NAME.verdict` per spec, equal on both DVUI drivers, except `tween_flip`: its walk-only checks (`(only dvui-walk ...)`, the old `dvui` lines) leave the engine other step lines, so the engine's are `tween_flip.dvui.verdict` (`scripts/spec-verdict.sh` takes `NAME.HOST.verdict` first; a BLESS of the walk removes it, so bless the engine after) |
| Hand edits | `lists.scm`: the old `expect count task 5` counted task nodes, which no locator finds (locators find elements); the `expect-tasks` line after it checks the same five. `real/search.scm`: `(css "label" :nth 0)` (the app has two lists of labels; the old `expect text label` took the first, a locator must be unique) |
| Lost on purpose | The old drivers' `ok N: STEP (C hole calls, O tree ops)` lines were never compared for these suites (only the sched suite's goldens hold them); every `expect calls` line is an `expect-calls` step. `expect-text` compares with whitespace collapsed (the old `expect text` was exact) |
| Stays `.txt` | tests/dvui/sched (15): its goldens are task traces compared over seeds 0 to 20, a contract of two hosts (SP4e made them specs of both drivers, 6.10). tests/dvui/window (10): the SDL3 window loop (`screenshot`, `idle`, `close`, `expect title`, real input, dispatch logs; dvui-test-window), which no spec driver runs headless. tests/dvui/boinktest (6): inputs of the `--boink-test` runner's own tests (its messages for an ambiguous selector, a miss, a model mismatch, a window step), not app tests |

### 6.9 Built (SP4c): the tests/blitz harness suites as specs

The desktop harness scripts (`--boink-ui`) of scripts/blitz.sh's `UI` list (M2 to M7, the work queue, perf/keys: 59) and `sets/labels` are specs beside their goldens, `tests/blitz/DIR/NAME.scm` with `(hosts blitz)` and a `NAME.verdict` each; their `.txt` and `.expected` files are gone, and spec-blitz runs them.

| Part | What it does |
|---|---|
| Converter | `scripts/spec-from-txt.py blitz TXT APP OUT [--first N,...]`: the 6.3 map on the harness vocabulary (script.rs's tokenizer, the dvui mode's); `args` a setup item; every selector `(css SEL)`, `@n` its `:nth n`; `key K [N]` N `(press "K")` steps in the chord spelling (`shift+Tab` `"Shift+Tab"`, `ctrl+s` `"Control+s"`); `hover` `pointer-move`; the host steps (`ime`, `drag`, `screenshot`, `mark`, `delta`, `bench`, `labels`) and every verb without a spec step (`type`, `toggle`, `focus`, `pointer`, `repeat`, `close`, `quit`, `expect rects`, `expect pixels`, `expect model`, ...) in `(only blitz ...)` blocks, a golden named from the repo root (`tests/blitz/m3/goldens/layout.rects`). The harness takes a selector's first match and a locator wants one: `--first` gives `:nth 0` to the locators of the lines where the harness's selector matched more than one element (found once by an instrumented harness run: 4 specs, m3/todos, todos-look, todos-flip and m5/ui-table) |
| Driver | `specsteps.rs` as the harness: host-line files are paths from the repo root (the lines file is in a gate's work directory); `BOINK_BLESS=1` writes the goldens; a check leaves the current window as it was (a `press` after `(expect-text ...)` of another window's element goes where the last action was, `m6/windows`); `allocs` checks the last update of the step before it, keyed by the spec's path (`BOINK_SPEC_SOURCE`, set by the gate: `m3/todos.add`), and `(host exit-heap MAX)` holds at the end; a disabled fieldset does not disable its first legend's controls (`queue/fieldset`) |
| Gate | `scripts/spec-driver.sh` takes `tests/blitz/*/*.scm`; an app on the desktop platform gets `--replace-dep` of `platforms/blitz/main.roc`, one that exposes `ops` the spec host's ops flavor (`scripts/blitz.sh spec-ops`: `boink flavor` of `spec.roc`), a `.boink` directory a boink build (`queue/svg_tpl`). The specs of tests/blitz run at `--opt speed`, the build of the harness suites (`roc build`'s default), since `tests/blitz/alloc_limits.txt` holds that build's counts (a dev build of switch_keys makes one more allocation in `perf/keys.shift`); the others stay at dev. Lines and outputs are per spec directory (`lines/tests_blitz_m3/todos.txt`), so specs of one file name in two directories need no new name (the SP4b refusal is gone). Mutants added: the two of examples/blitz/todos_l3/todos.roc that `sets` and `allocs` ran on `m3/todos.txt`: one more copy per update (killed at `host "allocs"`) and a toggle under `[].done` that changes a key (killed by the item label check) |
| Hand edits | A click on a disabled control (the script showed that nothing runs; a spec `click` refuses a disabled element): `(only blitz (host pointer SEL "0.5" "0.5"))`, the harness's press at the box's centre, in `queue/disabled` (2), `queue/fieldset` (4), `m3/textsync` (1). `sets/labels.scm`'s header (a gate since W1) |
| Lost on purpose | As SP4a: the harness's `.expected` logs (each step's events, the exit line `blocks N`); the spec checks and the driver's clean end stay. `expect text` compares with whitespace collapsed |
| Stays `.txt` | `m2/todos` (the release host's own harness script: scripts/package-blitz.sh's release smoke and the Windows bundle run it on a host without the spec feature; `scripts/blitz.sh ui` keeps it). `m0` (3: the M0 text-DOM driver `--boink-script`, which the release smoke also runs; the spec driver runs on Blitz). `sched` (16: specs since SP4e, 6.10). `real` (8: 7 task scripts of the `--script` text-DOM driver, SP4e's family; `search-ui` runs against real/run.sh's local servers, and needs run.sh to build the spec host and emit lines as tests/dvui/real/run.sh does). `dev` (16: `BOINK_DEV_STATE`, SIGTERM and the quit file of dev mode; the spec host has no dev feature, SP3d). `perf` (6: inputs of the timing tools biglist.sh, q5.sh, q5c.sh; no pass or fail). `sets` (3: todomvc, scopes, edits are inputs of trace comparisons between two builds, `BOINK_UI_TRACE`) |

### 6.10 Built (SP4e): the task scripts of both hosts as specs

The scheduler suites, tests/dvui/sched (15 task scripts of the DVUI script driver) and tests/blitz/sched (their 15 ports on the desktop's text-DOM `--script` driver, and search-real), are specs: one spec per app, `tests/dvui/sched/NAME.scm` with `(hosts blitz dvui)` and both apps in its setup (`tests/blitz/sched/apps/APP.roc`, the html port, and the DVUI app), one `NAME.verdict` for both drivers, and one task-trace golden `NAME.trace` for both. `tests/blitz/sched/search-real.scm` (real mode, `(hosts blitz)`) has a verdict only. The `.txt`, `.expected` and `run.sh` files of both directories are gone; `dvui-test-sched` keeps sched.zig's unit tests, the `--boink-test` runner's tests and the cookbook's task test, and `scripts/blitz.sh` has no `sched` or `bless-sched` (ci step blitz-test-1 runs `unit fiberpf scripted net real`).

| Part | What it does |
|---|---|
| `dispatch` | `(dispatch LOC EVENT "DATA")`: the element's own handler for EVENT runs with DATA, with no input simulated (the task scripts' `fire SEL EVENT "d"`, and `type SEL "t"` as `input`; on DVUI an entry's buffer takes the text first, as the old `type`). A host step (`Step.host_steps`) of the desktop, DVUI and web runners, so in `(only blitz dvui web ...)`; native refuses it. The web runner fires an event of that name that does not bubble (so only the element's handler runs), fails when the element has no handler for it, and takes the data `""` only: the runtime reads an event's data from its element (`tests/spec/specs/task_event.scm`). It is not `fill`: the desktop's `fill` types a key per character through Blitz (an input event each, and select all and delete first), and a debounced search, a typing indicator or a check by value then starts and cancels other tasks than the DVUI driver's one input event, so the traces would differ |
| `(host sim)` | A bare `sim` is a host line again (`Step.host_typed` refuses only `sim N`): a script whose world lines (`route`, `ws`, `process`, `file`) come before `sim` keeps that order, since `sim` starts the tasks of the mount, whose requests need their routes. A `sim` before any other step is `(setup (seed 0))`. The desktop driver's task layer records until a `host sim` step (as the DVUI driver's and the old `--script`), not real |
| Converter | `scripts/spec-from-txt.py sched TXT APP OUT --dvui-app APP`: the desktop script (html selectors), which the DVUI driver's CSS engine matches through its type aliases (`div` a `row`, `input` a `text_input` or `checkbox`, `main` the first `column`); `click` the spec click, `type` and `fire` `dispatch`, `toggle` `check`; a check without a pick on a selector that is not one id takes `:nth 0` (the old drivers read the first match); `expect texts SEL "a" "b"` an `expect-count` and an `expect-text` per match; the task layer's verbs (`route`, `ws`, `process`, `chooser`, `file`, `max_tasks`, `real`, `sim`, `expect running/sent/conns/abandoned/clipboard/file`) host lines. Without `--dvui-app` the spec is the desktop's (search-real) |
| Drivers | Both print the task layer's trace (`  @T ...`, the simulation's) to standard error after the start, each step and the end (`tasks.takeTrace`, `tasks::take_trace`); the desktop also prints the run's hole and keys calls (`[host] calls N`) and, as the old `--script`, allows the live Roc allocations of abandoned tasks (R14, the crash spec) |
| Gate | `scripts/spec-driver.sh` takes `tests/dvui/sched/*.scm` (the desktop at `--opt speed`, the old sched build; DVUI at speed and dev). A spec with a `NAME.trace` runs at `BOINK_SIM_SEED=0`: its verdict lines and its trace lines must equal the goldens; then at seeds 1 to 20 its verdict lines must equal `NAME.verdict` (a failing seed is printed with its replay line). The desktop holds the seed-0 run to the old hole-call limits (`CALLS`: ticker 233, rules 160; got 202 and 139). `BLESS=1` writes `NAME.trace` too. Mutants on both drivers: the scopes app's `all!` with its first child as fast as the second (`nap!(c, 10, "x")`: the log is the same, the trace is not; killed by the trace golden), and its `all!` with three children of 10 ms that log their ends, the log then made `all ` and their order (seed 0, start order, gives the spec's `all x,y,z`; seed 1 another order; killed by the seed sweep at `expect-text`). A tie of two `race!` children is no seed mutant: the race takes the first child in list order of those done at that time (mirrors with zig's two mirrors at 70 ms passes every seed) |
| Same traces | The desktop's traces equal the DVUI goldens line for line, on the Blitz harness as on the text-DOM driver before: the old desktop parity check (tests/blitz/sched/run.sh against `DVUI_GOLDEN`) is now one golden both drivers compare with |
| Lost on purpose | The old drivers' per-step counts (`ok N: STEP (C hole calls, O tree ops)` on DVUI, `(N ops)` on the desktop): tree ops and DOM ops differ by host, so a shared golden cannot hold them, and hole calls per step come back with RT1's declarative `expect-react` checkpoint (BOINK_CONSOLIDATE RT1); the scripts' own `expect calls` lines are `expect-calls` steps and pass on both drivers. The `mount:` and `passed: N events ...` lines. `expect-text` compares with whitespace collapsed |

### 6.11 Built (SP5a): the app's page as served, `(bare)` explicit

The web runner opens an app's page as `serve.mjs` serves it, with the app's own stylesheets (`examples/NAME/www/style.css`, a `<style>` of the page), as a user's browser shows it. A spec that needs the desktop window's geometry (no stylesheet) says so in its setup with `(bare)`, as it names `(page ...)` or `(hosts ...)`; nothing outside the spec (a flag of the run, a list in the gate) changes the page.

| Part | What it does |
|---|---|
| `(setup (bare))` | `Step.Setup` gains `Bare` (no arguments, once). The web runner opens `BASE/NAME/?manual-time&bare` for it: `serve.mjs` drops the page's `<style>` blocks and `<link rel="stylesheet">` (6.7). Without it the URL is `BASE/NAME/?manual-time` (and `&resub` for the host line). With `(page ...)` it is an error, "bare is for an app's page on serve.mjs; a served page (page ...) is opened as its server sends it" |
| Other runners | They have no stylesheet and ignore it: `Native.run` reads no `Bare`; `Emit.driver` leaves it out of the desktop, DVUI and walk drivers' lines with `page` and `hosts` (the DVUI driver's tokenizer would take an unknown first word for a step), so their lines, and verdicts, are unchanged. `Emit.lines` and `Emit.read` keep it as the line `bare` |
| Verdicts | Verdict lines carry no setup: no golden changed |
| Specs | Every spec in `tests/parity/specs` (59) has `(bare)`: they are the desktop parity checks, and `scripts/spec-from-txt.py parity` writes the line. Run once both ways (SP5a): every existing spec passes with `bare` forced on all; with `bare` on none, 14 fail, which are the specs that need it: `todos_flip` (examples/todomvc_l3's `style.css` makes an add move the rows: two FLIP animations where it expects `expect-animating false`), and 13 whose `expect-rect` or `expect-scroll` numbers are the desktop window's geometry, which the shared page's `<style>` (body `font: 20px`, `padding: 20px`) moves: `anim_timing`, `engines_flip_leave`, `-reduce`, `-remove`, `-reorder`, `-revive`, `engines_glide`, `flip_batch`, `flip_leave`, `-reduce`, `-remove`, `-reorder`, `-revive`. No spec outside tests/parity/specs needs it The new `examples/todomvc_l3/specs/styled.scm` (web only) checks the styled page: a todo's destroy button is hidden by `style.css` (`display: none`) until the pointer is over the todo |
| `--serve-dir DIR` | `scripts/spec-web.sh ROC OPT PORT --serve-dir build/NAME [SPEC...]` runs the specs (default: spec-web's list) against the apps another build put in `build/NAME` (`build/boink-OPT`, `build/l3-sets-OPT`), served by `serve.mjs` with `NAME` as its build: the script builds no app (each spec's app must be in DIR) and runs no mutant or served-page spec; the goldens are the same. Work files in `.tmp/spec-web-NAME/` |
| Mutants (`spec-web-mutants`) | The runner that ignores `(bare)`: `todos_flip` fails (an add on the styled TodoMVC moves the rows). The runner that always adds `bare`: `styled` fails at its `expect-css` (the destroy button shows) |
| Native skips | `platforms/spec/run.sh` asks `Emit.driver` (tests/spec/emit.roc, `--host native`) about every spec and skips only on its `skip` line, so a web-only spec's app is not built for the skip, and a spec whose `(hosts ...)` names native runs: `tests/spec/specs/hosts.scm`, `(hosts native web)`, on native and in spec-web. Its mutant: the script that skips every spec with a `(hosts ...)` (with the desktop's skip line, which names native) fails `hosts.scm`. `SPECS="A.scm ..."` runs only those specs, with no mutant |
| Release | 0 B: `serve.mjs` and the runner are test tools; `runtime.js` and the pages are unchanged |

### 6.12 Built (SP5b): the example specs of the apps, and the mutants in parts

The web e2e tests move to specs beside their apps (SP5c to SP5i). Those specs run in a step of their own, on the apps the zig build makes, and the mutant steps are split before later batches add mutants.

| Part | What it does |
|---|---|
| `spec-web-apps` | `scripts/spec-web.sh ROC OPT PORT --apps [SPEC...]` (zig build and ci step `spec-web-apps`). Default SPEC: every `examples/*/specs/*.scm` of a serve.mjs page that spec-web's two lists do not hold. A spec of `examples/NAME` is of a serve.mjs page when its app is an html one (`(app "...")`, not `dvui`), or when its page is `(page "/NAME/...")`: serve.mjs serves NAME there. The deploy examples' pages (`/`, `/items/3` of examples/ssr and examples/spa) belong to e2e-deploy. The apps come from `zig build web-apps` in `build/OPT` and the runner from `spec-web-build` (the step depends on both, unless `-Dprebuilt-apps` and `-Dprebuilt-spec-web`, which ci.sh passes after its steps `apps` and `spec-web-build`, SPW2), and the script builds none: it fails at once when `build/OPT/web-apps.stamp` (written last by web-apps: `scripts/build-stamp.sh` and the flavor) or the stamp of `spec-web-build` is missing or not the tree's, and a missing `NAME.wasm` is an error that names the step. App and page specs run on one runner with `--base` set to the server's URL, where an app spec opens `/NAME/?manual-time` as before. No mutant. Work files: `.tmp/spec-web-apps/`. Today the set is empty: counter, fetch, ports, styled and the hydrate pages are in spec-web's lists, so the step reports none and passes. SP5c adds the first specs |
| Chunks | Every mode of `spec-web.sh` runs its specs at most `CHUNK` (default 25) to one call of its runner (the one of `spec-web-build`; `--serve-dir` and `--apps` build their own once), and each call has `timeout 300`, so a longer list never meets one call's limit. The chunks cap each runner call, not the job: the calls run one after the other, so a long `--apps` list can still pass a ci job's 600 s cap (today `--apps` runs 0 specs), and is then split as the mutants are. The lines of the calls go one after the other in `out/web`, and each spec's part is read from there as before. Every run ends with its elapsed seconds (`spec-web: ok (N s)`) |
| `spec-web-mutants-1` to `-7` | `--mutants K/N` takes the mutants whose number (in the order of the script, from 1) is K modulo N: the runner mutants, the changed golden line and the served mutants count alike. `1/7` to `7/7` are the zig build and ci steps (13 or 14 each of the 96: the 19 of SP5b, SP5j's 9 of the store (6.14), SP5d's `check` without a click, killed by `fields.scm`'s click count, SP5e's 9 of the ports, task failures and timeouts (6.15), SP5f's 5 of picked files, saves, `pointer-up` and `drag` (6.17), RT1b's 2 of `expect-react` (17.6), killed through `scripts/react.sh check`, SP5g's 3 of the debug check's steps (6.16), JF2's 6 of `javascript:` URLs, XS1's 35 of handler texts, properties, style declarations, names, form fields and U+FEFF, SA1's 6 of SVG animation, and TC4's of `close_modal!`). `--mutants` alone, zig build `spec-web-mutants`, still runs all of them. Each part ends with `spec-web: R of the 96 mutants run (part K/N), each killed`. All 19 took 421 s after SP5a, which is 70 % of a ci job's 600 s cap; with two parts and 29 mutants a part took 246 s. A runner mutant is mostly its runner's build (one `roc build`, about 30 s), so a part builds its runner mutants' runners at the same time, `BUILDS` (default 3) at once, before it runs them (`runner_mutants`, two passes), and takes the apps of its mutants' specs from the build of `spec-web-build` (`need_app`); the runner mutants come first in the list, so every part gets five or six. The three parts then took 130 to 145 s each with 29 mutants, and take 152 to 195 s each with 38 (SP5e, two runs beside other ci steps), at a peak of 2.7 to 2.8 GiB (medium), and 220 to 237 s each with 43 (SP5f, beside spec-blitz and other sessions' jobs), so three parts stayed under 250 s; with 48 (SP5g) the three parts took 266 to 279 s, so SP5g made four parts; with 54 (JF2) the four took 314 to 353 s on a busy machine, so there are five parts since JF2; with 81 (XS1, SA1) the five took 212 to 402 s on a busy machine, so there are seven parts since. The parts can run at the same time in one tree (two medium slots): each has its own work files (`.tmp/spec-web-mutants-KofN/`) and serves the site of `spec-web-build`, which no run writes (a served mutant serves a copy of it with its changed file), so none rewrites a wasm another's server reads; and each server takes the first free port from the given one where its own process listens (`serve_on`, checked with `ss`), so the parts' servers never answer each other's runners |
| `spec-web-build` (SPW1) | `scripts/spec-web.sh ROC OPT PORT --build` (zig build and ci step `spec-web-build`) builds what the runs of spec-web's two lists open, into `.tmp/spec-web-build/`: the app of every spec of the lists and of every mutant's spec (the check flavor, into its site's `build/OPT`), `examples/hydrate_l3` with its static render, and the web runner (`web.bin`), `BUILDS` (default 3) roc builds at a time. It ends with `stamp`: the roc version, OPT and one hash of the content of the files its apps, the web host, boink and the runner are built from (git's list of the tree, tracked and new files), and `spec-web.sh` and `scripts/spec-parity-mutants.txt`, which say what it builds. `spec-web` (`--no-mutant`), the mutant parts (`--mutants K/N`) and BLESS runs build none of it: each checks the stamp against the tree first and fails at once, never rebuilding, when the build is missing, did not finish (no stamp) or is stale ("the tree changed since it was built", with both stamps), and fails a spec whose app the build lacks. What a mutant changes is still built in the part that runs it: its runner (`runner_mutants`), or its app or package (`served_mutant`), as those builds are the mutants themselves. zig build `spec-web` and `spec-web-mutants-N` run `spec-web-build` first, unless `-Dprebuilt-spec-web`, which ci.sh passes after its step `spec-web-build`. serve.mjs serves an app at `/NAME/`, so two apps of one name (`tests/parity/modal/app.roc` and `examples/modal_l3/app.roc`) cannot both be on the site: the first in the list is, and the other is built beside it (`other/SOURCE.wasm`) for the served mutant that serves it (TC4's, on `examples/modal_l3/specs/modal.scm`). Why: `spec-web` built its 52 apps, hydrate and its runner in its own job, and was killed at the 600 s cap under load before a spec ran |
| `spec-blitz`, `spec-blitz-mutants-1` to `-3` | `scripts/spec-driver.sh HOST ROC ZIG [HOST_OBJ] --mutants [K/N]` runs only the mutants, on the step lines of the specs, with no spec run (work files `.tmp/spec-HOST-mutants/`, with K/N `.tmp/spec-HOST-mutants-KofN/`, so the parts can run at the same time). `scripts/blitz.sh spec-host` and `spec-ops` hold `.tmp/blitz/host.lock`, as the spec build and the plain one write the same cargo `libhost.a`, and they replace a host file only when it changed, by a rename, so a part that links an app meanwhile reads a whole file. zig build `spec-blitz` now passes `--no-mutant`. `spec-blitz-mutants-1` and `-2` (`1/2`, `2/2`) split the 11 desktop mutants (counter, timers, the five parity families, the two todos mutants, the sched trace and seed mutants), and `spec-blitz-mutants` runs them all. A mutant's check of its first failing line (the parity check named in `scripts/spec-parity-mutants.txt`, the allocs line, the item label check) is now part of `kill_mutant` (`FIRST AT` arguments), so a part that skips the mutant skips its check too. The DVUI drivers keep specs and mutants in one step. Why: the whole desktop step took 530 s and 544 s under load (load averages 16 to 46; RT1a measured 544 s before SP5a), against 232 s for SP4e |
| `spec-blitz-1`, `-2`, `-3` (SP5k, SB1) | `--no-mutant K/N` takes the specs of the apps whose number is K modulo N: the apps are numbered from 1 in the order the driver's `specs` list names them first (a spec's first `(app "PATH")` with no host word; a spec without one counts as an app of its own), so the specs of one app run in one part, which builds that app once. Work files `.tmp/spec-HOST-KofN/`, so the parts can run at the same time in one tree, and each asks `scripts/blitz.sh spec-host` for the host under its lock first. `1/3` to `3/3` are the zig build and ci steps (90, 97 and 98 of the 285 specs); zig build `spec-blitz` (`--no-mutant` alone) still runs all of them. Each run ends with `spec-HOST: R of the T specs run (part K/N), each equal to its golden`. Not halves of the list: the costly runs come in runs of one directory (the 15 seed sweeps of `tests/dvui/sched`, the 16 `tests/blitz/queue` specs, `tests/blitz/m5`), one app each, so each part gets about a third of each. Each part also builds `emit.roc` and checks the spec host (about 20 s warm, about 40 s when cargo rebuilds the spec flavor). Why two parts (SP5k): the specs alone took 466 s at load 8 to 9 after SP5b, 78 % of a ci job's cap. Why three, by app (SB1): with 285 specs, `spec-blitz-1` (every other spec) took 259 s on a quiet machine and 576 s at load 14 to 16. Three parts of every third spec built 112 apps where two built 95 (an app of many specs, such as a parity app, was built in each part), and took 478 s together against 445 s for the two; by app, the three build 75 apps and take 103, 136 and 121 s warm (360 s together, at load 6 to 8), against 184 and 222 s (406 s) for the two parts of every other spec, measured one after the other in one tree, at a peak of 1.6 to 2.0 GiB (the two parts 2.7 to 2.9 GiB). spec-dvui (191 to 231 s, specs and mutants in one run) stays one step: 32 to 39 % of the cap, and a split would take three steps (two spec parts and its mutants), as the desktop's |
| `spec-dvui-1`, `-2`, `-3`, `spec-dvui-mutants` (RN1) | The same parts for the DVUI spec driver: `scripts/spec-driver.sh dvui ROC ZIG HOST --no-mutant K/3` takes the specs of every third app, `--mutants` the mutants (zig build and ci steps; work files `.tmp/spec-dvui-Kof3/`, `.tmp/spec-dvui-mutants/`). On nightly-2026-11-30-67e986d the whole step, every spec at `--opt speed` and `dev`, ran past a job's 600 s cap. `zig build spec-dvui` still runs it whole; ci runs the four parts. `spec-dvui-walk` has the same four parts since 2027-01-01 (501 s in one job with no cap) |
| ci | `scripts/ci.sh`'s default list holds `spec-web-mutants-1` to `-7` (`-6` and `-7` since XS1, `-5` since JF2, `-4` since SP5g, `-3` since SP5j; `-1` and `-2` were the halves before) and `spec-web-apps` after spec-web, and `spec-blitz-mutants-1`, `-2` after the spec parts. ci step `spec-web-mutants` is gone; zig build keeps it. Since SP5k the list holds the parts of `spec-blitz` in place of it (`spec-blitz-1`, `-2`; `-3` since SB1), which zig build keeps, as it keeps `test` beside its parts (CI4). A run of a Blitz step that uses the host (`spec-blitz-*`, `spec-blitz-mutants-*`, `blitz-test-*`, the window steps) without the step `blitz-host` runs `blitz-host` first, a heavy job of its own, so the host's cargo build is never part of a step's 600 s (SB1); only `--skip blitz-host` leaves it to each step. In the same way a run of `spec-web` or a `spec-web-mutants-N` part runs `spec-web-build` first, a job of its own, and they run with `-Dprebuilt-spec-web`; after a failed build they fail without a run ("not run: spec-web-build failed"), and only `--skip spec-web-build` leaves the build to each step (SPW1). The web steps pick their port inside their job (`ported`, CI5); the desktop parts take no port. The roc shim is written beside itself and renamed, so two ci runs in one tree never run a half-written one |
| Release | 0 B: test scripts and build steps only |
| TodoMVC (SP5d) | The 15 behavior tests of `examples/todomvc_l3/tests/` are specs in `examples/todomvc_l3/specs/` (on the web with the page's `style.css`, 15 also on native since NF1 and NF2; styled and add_calls are web only: add_calls holds the add's 12 hole calls, which native's TestHost, with no read sets, counts as 16; TodoPage's helpers are locators such as `(css ".todo-list li:nth-child(1) label")`). spec-web-apps runs them on `build/OPT`; `scripts/boink-e2e.sh` part 1 (e2e-templates-1) and `scripts/l3-sets.sh` run every spec of that directory with `--serve-dir` on `build/boink-OPT` (todomvc) and `build/l3-sets-OPT`, with the same goldens. `key_calls_test.roc` stays (the counts of the template run, RT1f), with the counts the behavior tests had: the allocations of an add and a toggle, TODOMVC_EDIT_CALLS, the labels report. New step `dblclick LOC`: on the web Playwright's `mouseClick` with `clickCount: 2` at the element's middle (`Missing.dblclick!`), natively two clicks and the event; the desktop and DVUI drivers refuse it ("does not read it yet"). The web `check`/`uncheck` go through `Missing.set_checked!`, a click when the state differs (as in a browser and as Native's Check), an error when the click left it unchanged: roc-playwright's `check!` finds the element with `querySelectorAll`, which cannot read the runner's `#app >> css=` selectors, so every web `check` failed (no spec had one before) |

### 6.13 Built: the macOS runner

A fifth runner reads the same canonical lines (`Emit.driver`, host `macos`) on the macOS platform's `.boink` apps (row T17s of `docs/TEMPLATE_TARGETS.md`). It was built in step M3 and has grown with the later steps (M4, M6, M7, M11 to M13, M16 to M20a); this section is the whole description. Two hosts run it, one spec mode each: the Linux test host (`platforms/macos/engine/linux_host.zig`: the engine adapter with a recording sink) and the Swift test host (`platforms/macos/host/test/Spec.swift`: the real AppKit applier). A file whose first line is `test "NAME"` is a spec; any other file is a step list of the same hosts (`tests/macos/*.steps`, the older form of M0 and M2). A spec is written and passes on the Linux test host first; the runner checks that the Swift layer gives the same verdict lines.

| Part | What it does |
|---|---|
| Vocabulary | `(setup (app "PATH.roc" macos))`: one app of the macOS view vocabulary (`Step.view_of`, `Step.app_for`). The setup may also give `(local-storage "K" "V")` and `(session-storage "K" "V")` (the app's store before the start; a test build never reads UserDefaults) and `(file "NAME" "TYPE" "TEXT")` (a file the steps `files` and `drop` pick), and `(folder "NAME" ("PATH" "TEXT")...)` (a folder fixture for the services of the test host; PATH is relative, with no `.` or `..` part). The specs of the macOS apps live in `examples/macos/APP/specs/` (the other gates do not read that directory) |
| Locators | `role R "NAME"` (R: button (a `button` or a `file-button`), checkbox, textbox, slider, combobox, listbox, radiogroup, tablist, progressbar, img, separator, list, listitem, as the tags of `packages/macos`; NAME, the accessible name: the element's `aria-label` when it is not empty, else its text, else its `title`, else an `image`'s `symbol`; a `placeholder` is not a name), `label "T"` (the `aria-label` when it is not empty, else the `title`), `text "T"` (the innermost element whose text is T), `css "TAG"` (a macOS tag), each with `@N`. `test-id` fails: the schema has none |
| Verdict lines | Those of 3.4, on stdout; the log, the convention reports and the `dump` go to stderr. Exit 0 passed, 1 a failed step, 2 a bad file |
| `expect-react` | Refused (`Step.refusal`: "the macOS runner reads no reactivity counters yet"), so a spec with a checkpoint gets its `NAME.macos.verdict` refusal golden; the adapter's engine has the counters (RT1a), the runner does not read them yet |
| One grammar | The grammar is the canonical line of `Emit.step`. The Roc `Emit.read` is its one definition; the Zig and Swift hosts each have a tokenizer (words, quoted strings, a bare `#` starting the place comment) and the same step table, as the desktop and DVUI drivers have theirs. `Step.macos_runs` lists what the runner reads; everything else is refused by `Step.refusal` (`wait` and `until` need real time, which the runner has not) |
| Fake clock | TIMER records and `every` subscriptions fire on `advance MS` in time order (a timer first on a tie; at most 10,000 fires), each as one turn; an `every` fires `boink_engine_fire` with the time in ms. The task scheduler's timers (a sleep, a request's timeout, a worker's deadline) are on the same clock. Animation values (`expect-anim`) and display-paced surfaces (`frame`) use their own controlled time, moved by the step |
| Sizes | Dumps and checks are structure only: no laid-out sizes (decision O5). `expect-visible` is one matching element |
| Gates | `zig build macos-linux-spec` (`scripts/spec-macos.sh`: every spec of `examples/macos/*/specs`, and the specs `tests/spec/specs/host_steps.scm` (the test host steps below), `hidden_acts.scm` and `hidden_tasks.scm` (RL2; on native `hidden_tasks` is refused with one line, `hidden_tasks.native.verdict`, as native starts no task node, NT1), the app built for x64glibc and linked with the test host, the verdict lines against `NAME.verdict`, and a mutant, the counter without its +1). On the Mac: `scripts/macos.sh spec APP NAME` (the workflow's `spec APP NAME` lines of `ci/macos-jobs`), the same golden |

Steps, by area. The core steps are the shared ones; a host step is written `(only macos (STEP ...))`.

| Area | Steps | Rule |
|---|---|---|
| Core | `click`, `fill`, `check`, `uncheck`, `select-option`, `submit`, `advance`, `expect-text`, `-value`, `-visible`, `-absent`, `-attr`, `-no-attr`, `-checked`, `-disabled`, `-count`, `-law`, `-calls`, `-writes`, `-blocks`, `-subs` | `calls` and `writes` (the tree-writing records: CLONE, TEXT, ATTR, PROP, BOOL, STYLE, MOVE, REMOVE) are those of the last action; `expect-law` is no convention report and no failed `expect` so far; `expect-subs` is SUB less UNSUB records; a `click` on a `row` selects it |
| Controls (M7) | `slide LOC N`, `dump`, `screenshot "NAME"` | the slider takes N inside its range, as an NSSlider does, and sends `input` with the value it holds (the Linux host clamps to the element's `min` and `max`); `dump` writes the tree on stderr; a screenshot is a PNG artifact for a person, the Linux host draws nothing |
| Keys and pointer (M7) | `press "Meta+n"`, `pointer-move LOC` | `press` is at the focus: the chord (`Control`, `Alt`, `Shift`, `Meta` for Control, Option, Shift, Command, and `Primary` for Command (row KE0); the key options `:code`, `:composing` and `:altgraph` are refused (`Step.refusal`); a key of `Mac.Key` in DOM spelling: a letter or digit, `F1` to `F12`, `Enter`, `Escape`, `Tab`, `Backspace`, `Delete`, `Home`, `End`, `PageUp`, `PageDown`, `Arrow*`, `-`, `=`, `,`, `.`, `/`) becomes the word of the schema (`cmd+n`, `docs/BOINK_SCHEMA.md` 21.2); the Mac runner makes a key-down `NSEvent` and sends it through `NSApp.sendEvent`, so the key monitor (`Shortcuts.swift`) takes it before AppKit; the locator form is not read. `pointer-move` puts the pointer at an element: the hover targets it left get `leave` (innermost first), those it joined get `enter` (outermost first); a move to an element with no hover target leaves them all (the Mac runner calls `Host.hover`, not the window server) |
| Lists (M6) | `scroll LIST FIRST COUNT`, `expect-rows LIST N`, `expect-views LIST MIN MAX` | `scroll` moves the table to row FIRST and the list reports the rows it sees (the Linux host, which has no table, sends "FIRST COUNT"); `expect-rows` is `numberOfRows` (C3); `expect-views` the cell views the table holds (C2; the Linux host counts the mounted rows, at most 30) |
| Focus (M6, M7) | `focus LOC`, `blur LOC`, `expect-focused LOC` | the focus is the window's first responder: an enabled text field (its field editor, mapped back to the field) or a text area's text view, the views of the key view loop without Full Keyboard Access. `focus` makes the element the first responder (`makeFirstResponder`); any other element keeps the focus where it was. `blur` gives the focus to the window when the element has it. At the start the first text field or text area in the tree's order has the focus (`Host.focusFirstKeyView`; the Linux host does the same). A row of a windowed list sends `focusin` when the focus enters it and `focusout` when it leaves (Lists.swift; the Linux host's `moveFocus`), so the engine keeps that row mounted when a scroll takes it out of the window (the schema's `pin`). The Mac runner runs the main queue once after `focus` and `blur`, so the row's events come within the step. `press` applies the text-entry rule (docs/BOINK_SCHEMA.md 21.2) at this focus |
| Input methods (MC-S9) | `ime preedit "TEXT" [CURSOR]`, `ime commit "TEXT"`, `ime clear-commit "TEXT"` | an input method at the focused text field or text area: the Swift host calls the editor as an input method does (`setMarkedText`, `insertText`, `unmarkText`), then runs the run loop once; the Linux host has a model of the composition at its caret. A composition begins at the caret (on the Mac the end of a selection), a preedit sends nothing, an empty preedit cancels, a commit sends one `input`; `expect-value` of the composing field gives its text with the preedit. `ime enable` and `disable` are refused (`Step.refusal`). Spec: `examples/macos/controls/specs/ime.scm` |
| AppKit counters (M17) | `expect-appkit COUNTER MIN MAX` | the AppKit work since the last action: `makeView`, `constraints` (activations), `insertRows`, `removeRows`, `moveRow`, `reload` (the table's `reloadData` calls), `stringValue` (text sets), `insertAnimated` and `removeAnimated` (the table's row inserts and removals that animate), the effect of each (`insertFade`, `insertSlideUp`, `insertSlideDown`, `insertSlideLeft`, `insertSlideRight`, `insertGap`, and `removeFade` to `removeGap`: the row kinds `row_fade`, `row_slide`, `row_gap`), the swaps of a stack by the `CATransition` type they play (`transitionFade`, `transitionPush`, `transitionMoveIn`, `transitionReveal`: `transition:swap`), the subtype each passes (`transitionFromLeft`, `transitionFromRight`, `transitionFromTop`, `transitionFromBottom`), `swapLayerFlipped` and `swapViewFlipped` (swaps whose layer is geometry-flipped, whose view is flipped; the Linux host passes `swapViewFlipped`), the stack disclosures `discloseShow`, `discloseHide` and `discloseNeighbours` (those whose animated layout moved another view of the stack), the layer plays with a spring timing `springPlay`, the starts of a `play:` loop `playStart`, or of the records `ops` and `handler`. The Mac runner counts them in test builds only (0 B in release) and prints them with the engine, apply and layout milliseconds of the action on stderr (reported, not judged); the Linux host has no AppKit, so it counts `ops`, `handler` and the table's counters (`insertRows`, `removeRows`, `moveRow`, `reload`, `rowsChanged`, `insertAnimated`, `removeAnimated`, the effect counters and the diagnostics `fadeInMarked`, `finishWindowed`, `animatedChangeNone`, `noneDelta`, `noneMarks`, `noneFadedOut`) from a model of Lists.swift (its list state, the window report as a turn of its own) and the swap, disclosure, spring and loop counters from a model of Anim.swift, and passes `makeView`, `constraints` and `stringValue` |
| Animation (M16) | `expect-anim LOC "opacity=0.5 dx= dy= mx= my= sx= sy= rotate= m12= m21= fx= fy="`, `expect-leaving N`, `motion reduce` or `no-preference` | the values a layer has at the animation's fake time (Core Animation's `timeOffset` on the Mac, `anim_eval.zig` on Linux), to 2 decimals; `expect-leaving` counts the blocks waiting for `left`; the spec mode starts with motion on, whatever the Mac's Reduce motion setting. The step list verbs `left` and `left late` end an outro; `m12`, `m21` (the rotation matrix terms, as CSS `matrix(a b c d e f)` reads them in a y-down plane: a `rotate(90)` is clockwise on screen, `m12=1 m21=-1`) and `fx`, `fy` (a FLIP's offset on screen, y down, in multiples of its delta length per axis: a row that moved down starts at `fy=-1`, one that moved up at `fy=1`) are signed and only the Mac runner has them: the Linux host fails the step with that reason (`NAME.linux.verdict`, which `scripts/spec-macos.sh` takes as the golden when it exists) |
| HTTP (M12) | `stub-http`, `stub-http-reject`, `run-effect N`, `expect-pending-effects N` | the rules of `Native.roc`: a request waits in send order until `run-effect` answers it from the last stub for its URL; a timeout, a cancel and a superseded fetch take it out of the waiting; the timeout is a timer of the task scheduler on the fake clock. The simulation is one Zig module (`platforms/macos/engine/tasks.zig`, the test entries `boink_engine_test_*` of `boink_engine_test.h`) that both test hosts call; a spec run turns it on, so no request leaves the process. Live HTTP is not a spec: `scripts/macos.sh live APP` runs the step mode with real requests to a `python3 -m http.server` on 127.0.0.1 (the step `await-http`) |
| Places (MC-S15) | `expect-rect LOC X Y W H` | the element's view in the window's content, from its top left, in points, to 0.5. The Swift host alone: the Linux test host has no layout, so a spec puts these steps last and has a `NAME.linux.verdict` |
| Surfaces (M19) | `frame MS`, `step-source "NAME" N`, `expect-surfaces SHOWN TICKING MS`, `expect-scene LOC "FORMS"` | `frame` moves the controlled frame clock and draws one frame of each display-paced surface; `step-source` moves a synthetic source (`synthetic.wave`, `synthetic.level`) on N steps; `expect-surfaces` counts the surfaces and those on the frame clock and reads its time; `expect-scene` is the surface's last frame, its drawing steps as forms in scene units (`(fill WORD X,Y ... close)`, `(stroke WORD WIDTH X,Y ...)`, `(save)`, `(restore)`, `(transform A B C D TX TY)`, `(opacity A)`) joined by a space, without upstream's `space` line. The Linux host resolves the scene in `scene_eval.zig`, the Mac in `Drawing.swift`. No pixel probes (a bad fit) |
| Close and Quit (MS-L1) | `close-window`, `expect-held "close"` or `"none"`, `quit`, `answer-question "Discard"` or `"Cancel"`, `expect-quit none`, `waiting`, `canceled` or `done` | the core `close-window` is the close button of the main window (`engine/lifecycle.zig` decides): `expect-held "close"` when the window stays (the app's `onclose`, or the sheet "Discard unsaved changes?" open or canceled), `"none"` when it closed and the app ended. `quit` is Command-Q (`applicationShouldTerminate`); `answer-question` clicks a button of the Discard sheet; `expect-quit` reads the quit: `none` (none asked), `waiting` (for the sheet or the app), `canceled`, `done` (the app ended, also by a close). The spec run keeps the app: the end is a state. The step list mode of the Linux host prints `close: ...` and `quit: ...` lines |
| Menus (MS-M2) | `menu "TITLE"... "ITEM"`, `context-menu LOC "ITEM"...`, `menu-button LOC "ITEM"...`, `expect-menu-item STATE "TITLE"... "ITEM"` | `menu` chooses an item of the menu bar by the titles of its menus (a slot menu has its slot's title, `File`); `context-menu` an item of the innermost context menu at the element; `menu-button` an item of a menu button. A disabled item fails the step. `expect-menu-item` reads an item of the menu bar: `enabled`, `disabled`, `checked`, `unchecked`. `press` gives a key to the `shortcut` elements, then to the enabled menu-bar item with those keys. The Linux host reads the tree; the Mac runner (step MS-M3) the NSMenus |
| Appearance (M20a) | `scheme dark` or `light` | the system appearance changes and each `media` subscription is told (`BOINK_APPEARANCE=dark` starts a test build dark) |
| Storage and files (M11, M13) | `files LOC "NAME"...`, `drop LOC "NAME"...`, `reload`, `expect-storage "K" "V"`, `expect-no-storage "K"`, `expect-saved "NAME" "TEXT"` | `files` picks setup files on a `file-button` (as its open panel does), `drop` on a `drop-zone`: each gets a handle in the engine (`hostlib/store.zig`; past 64 live it is refused) and the element gets one `files` event (the refused count, then `ID\tSIZE\tMIME\tNAME` lines). On a `file-button` with `folder` each NAME is a `folder` of the setup, picked as a folder handle (mime `inode/directory`). A picked file's URL is `file://<spec>/NAME`. `reload` is a fresh start (engine teardown, then `boink_engine_start` with the same flags): views, timers, tasks and picked files go, the store stays, the fake clock goes on. `expect-storage` and `expect-no-storage` read only the local store: no step checks the session store (`session-storage`). `Ctx.stored_keys!` (kind 73) lists the keys in byte order, which is the web's order (UTF-16 code units) for ASCII keys. A save (`Ctx.save_file!`, `save_copy!`) is recorded under its suggested name with no save panel and answers 200 with that name; `expect-saved` checks the bytes of the last save to NAME. The web runner seeds the store and runs `reload`, `expect-storage` and `expect-no-storage` (6.14), and `files`, `drop` and `expect-saved` (6.17); so does the desktop driver (6.2, ST1c), on an html `<input type=file>` as the web, and so do the DVUI drivers (6.2, ST1b), with `files` and `drop` on a node with `Dvui.on_picked` |
| Another window's storage change (ST8) | `storage-changed "K" "V"`, `storage-changed "K"` | Another tab or window changed (the one-word form removed) the local key K: the store has V as it holds a value (the text, or the base64 of a bytes value), and the `storage` subscriptions of that key fire with an empty event (`View.persist` reads the key again). The app's own writes fire nothing; a key no subscription listens to is no error. Runs on the native, web, Blitz and DVUI runners; the macOS runner does not read it. Native: also, as a host does, the native runner starts each mounted task node of `View.persist` (the label `persist N`: a handler that sends replies only) after every step, which is how it reads at mount and stores after a change; every other task node is still refused there; `tests/spec/specs/persist.scm` is the spec of both. The web runner sets the item under the app's key prefix and dispatches a `StorageEvent` of the local area on the page |
| Links and OS tools (DF5, OP2) | Blitz only, host lines: `(host expect opened ARG...)` checks the arguments of the one tool (`xdg-open`, `notify-send`) started since the last such check, `(host expect link "LINE")` the one line a link reported since the last; with no argument, that there was none. The spec host records the tools and starts none (`links.rs` `testing`; 0 B in the release host). Specs: `tests/blitz/links/links.scm` (clicks) and `enter.scm` (Enter on a focused link, LK1); host mutants `links-any-scheme` (both specs), `links-unparsable-silent` (an `href` the URL parser refuses logs no line, LK2) and `open-option` |
| Ignored calls (NV1) | Blitz only, host line: `(host expect log "LINE")` checks the one line the host reported since the last such check (with no argument, that there was none), as `expect link` does for a link. Spec: `tests/blitz/ignored/ignored.scm` (`navigate!`, `push_url!`, `replace_url!`, `port_send!`); host mutant `ignored-every-time` and an app mutant |
| Workers (M18) | `worker-pool N`, `await-work`, `expect-workers :running 1 :queued 7 ...` | `worker-pool` limits the worker threads (before the first job); `await-work` delivers each worker answer as a turn until no job is in flight (a test build delivers an answer only here, so counts after a step are the same in every run; at most 30 s of real time for each answer); `expect-workers` checks the pool's counts: `limit`, `live`, `running`, `queued`, `started`, `answered`, `lost`, `stopped`, `timed-out`, `dropped` |
| Test host (design 0010) | `host-answer "KIND" "TEXT" [:status N] [:hold]`, `host-event "NAME" "DATA"`, `expect-host "LINE"`, `expect-host` | Core steps that only the macOS runner reads; the other runners refuse them. The state is one Zig module (`platforms/macos/engine/spec_host.zig`, test entries of `boink_engine_test.h`), so both hosts behave the same, and it stays across `reload`. `host-answer`: the next request of the service KIND gets TEXT with the status N (200 if not given; the statuses of the service kinds: 2 canceled, 3 not here, 5 denied, 6 failed, 7 dismissed, 8 too large); answers of one KIND queue in order; `:hold` (TEXT `""`) waits until the task is canceled. A service takes answers by its own KIND; KIND `io N` answers a system call of kind N from a task, before the host's own code. `expect-host "LINE"`: the host made the request LINE, and the step takes it off the log, so two equal requests need two steps. `expect-host` with no LINE: no request is left in the log. A service records its requests; an answered `io N` call records `io N "TEXT"`. The KIND `open` answers the open request (kind 45), recorded as `open TARGET`. `Os.announce!` (kind 188) and a `<text aria-live>` whose text changes record `announce polite "TEXT"` or `announce assertive "TEXT"`. `host-answer "tcp-server" "PORT"` starts a line server on 127.0.0.1 before the next TCP connect (it greets with `welcome`, echoes `echo: LINE`, and closes after `bye`); each connect is recorded as `tcp connect HOST:PORT`. A closed `core.Worker` service (kind 151) records `worker close`. The KIND `pick-folder` answers `Files.pick_folder!`: TEXT is the name of a `folder` of the setup (with no answer the user dismisses the panel); the folder calls record `pick-folder`, `list NAME`, `file-in NAME/PATH`, `folder-in NAME/PATH`, `write NAME/PATH`, `delete NAME/PATH`, `make-folder NAME/PATH`, `remember NAME`, `recall`, `forget` and `make-file NAME`. `Files.reveal!`, `preview!` and `open!` record `reveal NAME`, `preview NAME` and `open NAME`, and the KINDs `reveal`, `preview` and `open` answer them. `host-answer "file-on-disk" ""` before `files` or `drop` makes the next picked file a real file, so the engine reads it on the IO pool and `await-work` delivers the answer. The notification kinds (180 to 182, core `Notify`) are recorded as `notify ID "TITLE"` with the parts that the post has (` subtitle "S"`, ` body "B"`, ` at MS`, ` sound`, ` actions ID,ID`), `notify cancel ID`, `notify permission` and `notify permission ask`; the KIND `notify-permission` with the TEXT `granted`, `denied` or `not-asked` answers the next post or permission request (`granted` with none). The TEXT `ask` leaves the system's question open until `host-event "notification-permission" "granted|denied"` answers the oldest one. `host-event "notification-click" "ID"` (or `"ID\tACTION"`) is a click; the host keeps at most 16 while no `<boink:notification>` is mounted. The media kinds (160 to 169, core `Media`) capture nothing: they are recorded as `media open audio` (with ` camera WORD` and ` device ID` when asked), `media record ID MIME`, `media finish ID`, `media close ID` (also at the end of the capture's scope), `media drop ID` (a recording whose scope ended before `finish!`), `media photo ID`, `media waveform NAME COUNT`, `media play URL`, `media permission NAME` and `media devices`; a level comes 50 ms later on the test clock (0.2, 0.4, 0.6, 0.8, again), and a recording or a photo is a picked file in memory (`recording.m4a`, `photo.jpg`). The KIND `media-permission` with `denied` or `granted` answers the next open, and the permission stays (`granted` at the first open with none); `media-play` answers the next sound, and with `:hold` it plays until a cancel, recorded as `media stop URL`. `host-event`: an outside event. NAME is `paste-text`, `paste-files`, `open-files`, `notification-click`, `notification-permission`, `region`, `media`, `drag-out` or `quit` (a channel may follow after a space); another NAME fails the step. `media` takes `"prefers-color-scheme dark|light"` or `"prefers-reduced-motion reduce|no-preference"`; `notification-click` and `notification-permission` are above. `paste-text "TEXT"` (`paste-text N`: TEXT N times) and `paste-files "NAME\tNAME"` (files of the setup) are a paste for the newest `<boink:paste>`; with none, nothing happens. `open-files "NAME\tNAME"` opens setup files with the app; the host keeps them until a `<boink:open>` mounts. `drag-out "NAME"` drags the file NAME out of its `<drag-source>` to another place: it records `drag file NAME` and sends `dragged`; `drag-out cancel "NAME"` records it and sends nothing. The event `quit` is a quit from outside the app, as the step `quit`. With `on_quit: Finish` work, `expect-quit` is `waiting` until `await-work` ends the work, then `done` |
| GPU surfaces | `surface "CANVAS" "SHOT" "PERCENT"` | on a line `(only blitz (host surface ...))`: the pixels of the GPU surface of the canvas against the program `$BOINK_SPEC_TWIN`, run with the words of the text of SHOT, which writes RGBA as hex; at least PERCENT of the pixels must be equal, each channel within 2. `scripts/spec-driver.sh blitz` builds tests/mandelbrot/twin.roc for it |

Specs (80 in 40 apps; each has a `.verdict` golden from the Linux test host):

| App | Specs |
|---|---|
| `counter` | `counter.scm` (the steps of `examples/counter_l3/specs/counter.scm` with the number as `css "text"`: the macOS tree has no `div`, so that spec's `expect-text (css "div") "+0-"` cannot run unchanged), `increment.scm` and `reset.scm` (upstream's, with a role locator, `-` for the minus sign and attribute checks in place of `expect-dump`) |
| `ticker` | `ticker.scm` (an `every` under `{#if running}` on the fake clock: ticks, Stop is an UNSUB, a second Stop subscribes again) |
| `contacts`, `bulk` | `search-select.scm`, `bulk.scm` (windowed lists, selection) |
| `gallery` | `controls.scm`, `ranges.scm`, `styles-text.scm`, `hover.scm`, `shortcuts.scm` |
| `pointer` | `pointer.scm` (EV7: the pointer events, hover chain, capture, lock, the order of a control's action and the click around it; two mutants of the test host) |
| `about` | `switch.scm` (also run on the bundle's executable) |
| `search` | `search.scm` (`{#await}`: pending, then, catch, a superseded search) |
| `fade` | `fade.scm` (intro, outro, revive, FLIP, reduced motion) |
| `http_fetch` | `answer.scm`, `timeout-cancel.scm`, `closed-port.scm`, `superseded.scm` |
| `bench_rows`, `bench_grid` | `rows.scm`, `grid.scm` (counts bound the work; the times are reported, `tests/macos/bench.md`) |
| `visualizer` | `scope.scm`, `echo.scm`, `bands.scm`, `shaders.scm` |
| `appearance` | `appearance.scm` (both appearances, a dark screenshot) |
| `stopwatch` | `initial.scm`, `start-stop-reset.scm`, `reload.scm` (laps kept in the store: a lap the setup put there, a lap kept across a reload, Reset clears the store) |
| `file_inspector` | `inspect.scm` (a picked fixture's size, type, SHA-256, start and URL, a saved copy, a drop, Clear), `disk.scm` (a file on disk is read and copied off the main thread) |
| `processes` | `processes.scm` (run, spawn, write, kill and cancel of real child processes; an environment variable; open) |
| `line_chat` | `line_chat.scm` (core `Tcp` over real loopback: the greeting, lines echoed, the server closes, a refused port, an ungranted one, a connection closed with its task) |
| `host_calls` | `host_calls.scm` (MC7: a release and a digest of a handle that is not there answer 4; a `num` other than 0 is the session area; a canceled task's storage write and removal change nothing) |
| `effects` | `effects.scm` (MC8: `<boink:effect>` task nodes at the top level, under `{#if}`, keyed, and in each row: each starts at its mount, and a removed row, a closed `{#if}` or a new key cancels its task. The one spec read by two runners: its setup names the web twin `examples/effects` too, and `scripts/spec-web.sh` runs it there against the same golden) |
| `names` | `names.scm` (AX4: the five controls with an `aria-label` by role and by label, a placeholder that is no name, a name from a hole that changes and then is empty); `kinds.scm` (an image, a progress bar, a list, a checkbox, a button and a file button by role and `aria-label`, which wins over the symbol, title and text; an image whose name becomes empty is named by its symbol) |
| `form` | `invalid.scm` (a text field shows no message until the submit touches the form; a checkbox is touched when it changes; an invalid submit sends nothing and shows each field's issue), `server.scm` (a valid submit sends the checked draft, Save is disabled while it runs; a 422 puts the server's text at its field; editing the field drops it; a 201 gives "Saved") |
| `workers`, `worker_limits` | `cancel.scm`, `policies.scm`, `crash.scm`, `draw.scm`, `quit.scm`; `spin.scm` (the pool limit with jobs that never allocate) |
| `focus` | `pin.scm` (M6: a focused row stays mounted when a scroll takes it out of the window, and goes when the focus moves to another row or leaves), `text-entry.scm` (M7: J alone does not fire while a text field or text area has the focus, Command-J fires everywhere) |

Mac-only checks of the test host. No spec step can express them (the Linux test host has no menu, no window and no accessibility tree), so they are step lists of the test build's step mode (`BOINK_STEPS`), run by `scripts/macos.sh` and by the `edit`, `edit-mutant`, `ax`, `shot` and `window` lines of `ci/macos-jobs` (the section apps of the workflow's Mac job: `scripts/macos.sh checks gated`, then `checks report`, which does not fail the job). Their steps print their own lines and no `=` line. All of it is in `platforms/macos/host/test/` (0 B in a release build: the `nm` step of the host section checks the release `libhost.a` for the symbols of the test code, `test_symbols` in `scripts/macos.sh`).

| Check | Steps | What is compared |
|---|---|---|
| Edit menu (`edit APP`, gated) | `key-window` (the window becomes key, so a nil-target menu action finds the focused field), `focus LOC`, `key WORD` (a key down through the main menu's `performKeyEquivalent`; `menu copy:` names the action of the item that fired, a key no enabled item takes fails; the run loop runs once before and after, so each key is one undo group), `pasteboard`, `set-pasteboard "T"`, `value LOC` (`value "VIEW" model "MODEL"`: the control's text and the value the engine last wrote), and `type`, `select`, `caret` on a `text-field` or a `text-area` | `tests/macos/edit-todos.out` (an NSTextField through its field editor) and `edit-gallery.out` (an NSTextView): Select All, Copy, Cut, Paste, Undo and Redo, the model after each. The mutant (`edit-mutant APP`, gated): the test host's Swift compiled without the Edit menu, APP linked with it; the steps must fail at a key |
| Accessibility (`ax APP`, gated once recorded) | `ax`: the window's tree through the NSAccessibility protocol, in-process (no TCC): `ROLE "NAME" FLAGS` per element, two spaces per depth, no frames; ROLE the AX role less `AX`, lower case, `.subrole`; NAME the label, else the title, else a static text's value; FLAGS `value="..."` (inputs), `disabled`, `focused`, `selected`, `unnamed` (a control that needs a name and has none); a group with no name and one child is left out; the first line `# ax APP light WxH`, the last `# unnamed: N` | `tests/macos/ax/APP.ax` after `start`. With no golden the tree is recorded only (the artifact's `ax/APP.ax`, for a person to read and copy there); `BOINK_AX_RECORD=1` records over one. The role locators of the app's specs with no element of that role and name after the start are reported (a note: a later step may make it) |
| Screenshots (`shot APP`, reported) | `start`, `render` with `BOINK_SHOT`, light and dark | nothing: `.tmp/macos/shots/APP-light.png` and `-dark.png` for a person (the `shots` artifact, 7 days) |
| Window (`window APP`, gated) | `resize W H` (`setContentSize`, then a layout: the content and the page must take the size), `close` (`performClose`: the transcript is written, then the app must end with exit 0 and the line `close: the app terminates` from its willTerminate notification) | the steps' own checks |
| Window (`window APP`, reported) | `keyloop` (`selectNextKeyView` from the window until a view comes again, at most 64: `keyloop text-field "..." > button "Add" > ...`), after the start and after `tests/macos/keyloop-NAME.steps`, with `-AppleKeyboardUIMode 0` and `2` (Full Keyboard Access off and on); `fullscreen` (`toggleFullScreen` and back, at most 5 s each) | nothing: the lines are in the log |

### 6.14 Built (SP5j): the store on the web runner

| Part | What it does |
|---|---|
| Seed | A spec with `(local-storage "K" "V")`, `(session-storage "K" "V")` or a store step gets a Playwright init script before its page loads (`addInitScript`, through `Missing.call!`: roc-playwright 0.15.1 has no `add_init_script!`). The page URL gets `spec-store=N` (N numbers the spec in the run); at the first load with that N the script clears both stores, sets the entries under the app's key prefix (runtime.js `storagePrefix`: the path of the page's `app.wasm`, then `:`) and marks the session store, so it seeds once. The runner checks the mark after the load (an error line if the script did not run). Scripts of earlier specs stay on the page and do nothing (another N) |
| `reload` | The page's URL loaded again, the mount awaited, then the location the page had (`history.replaceState`): the model, timers and subscriptions go, the store stays (the mark holds the seed off). The test clock starts again at 0 (macOS's fake clock goes on; no spec reads the time across a reload) and so does the runner's `back`/`forward` history |
| `expect-storage`, `expect-no-storage` | `localStorage.getItem(prefix + K)` |
| Key prefix | The runner does not read the prefix from the page (runtime.js has no room for a hook: its Brotli budget): `prefix_js` rebuilds it as `new URL('app.wasm', PAGE).pathname + ':'`, which is runtime.js's `storagePrefix` for a page that mounts `./app.wasm`, as every serve.mjs page does. `reload.scm` pins it: step 1 expects the lap the setup seeded to show, so a runner whose prefix is not the app's fails there even when seed and expect agree with each other (the mutant `app2.wasm` in both) |
| Mutants (`spec-web-mutants-1` to `-3`) | Runner: the init script seeds nothing (`reload` step 1), `reload` does not load the page (step 7, `expect-subs 0`), the init script seeds again at the reload (step 10), the store steps without the key prefix (`start-stop-reset` step 6), `expect-no-storage` inverted (`initial` step 5), the key prefix of another wasm in both `seed!` and `stored_value!` (`reload` step 1). App (`examples/stopwatch_l3/app.roc`, built on the mutant server): a lap stored under another key (`expect-storage`), Reset removes another key (`expect-no-storage`), `init!` reads another key (`expect-visible`, `reload` step 1) |
| Specs | `examples/stopwatch_l3/specs/`: `initial.scm`, `start-stop-reset.scm`, `reload.scm`, the macOS stopwatch's specs on the web twin `examples/stopwatch_l3/app.roc` (the time is `css "#clock"`, not the macOS tree's `css "text" :nth 0`; every other line is the macOS golden's, with `expect-count ... 1` for `expect-visible`, which the DVUI engine driver has not). `(hosts native web blitz dvui dvui-walk)`, the DVUI twin `examples/dvui/stopwatch_l3/stopwatch.roc` and `(seed 1)` (the task layer's simulation on the desktop and DVUI drivers): every runner gives the same verdicts (ST1c, ST1b). `examples/file_inspector_l3/specs/inspect.scm`: the macOS inspector's steps (with ids for the texts) on the DVUI twin `examples/dvui/file_inspector_l3/file_inspector.roc` (`Dvui.file_button` with `on_picked`), on dvui and dvui-walk; `inspect-html.scm`: the same steps on the html twin `examples/file_inspector_l3/app.roc` (a file input labeled "Choose file") on web and desktop, its digest and read checks in bounded `until`s (real work on the web; the native runner refuses `until`, and the DVUI drivers run it only after a `host real` line of their own) and no check of the URL (`blob:` on the web). Two specs, not one with per-host lines: a `NAME.web.verdict` is a refusal's golden to `spec-web.sh` (it builds no app for it), and `spec-web.sh --apps` takes a spec's lines by its `test` line, so an example spec with an html app must name `web` among its hosts |
| Release | 0 B: the runner and the specs only |

### 6.15 Built (SP5e): ports and task failures on the web, timeouts on the test clock

| Part | What it does |
|---|---|
| Ports | `emit-port`, `answer-port` and `expect-port-sent` run on the web, through `platforms/web/www/test-ports.js`, which serve.mjs puts in a page whose URL has `ports` (the runner adds it for a spec with a port step). Sends: the hook finds runtime.js's Map of outgoing port handlers by its first set (`boink.focus`, at the mount, before `init!` runs) and records each send, so `init!`'s are seen as on native. `emit-port` is `app.sendPort` and fails when it fired no subscription (the wasm export `fire`, counted by the hook), as on native. `answer-port N` answers the N-th port call (the Map of `app.onPortCall`, found after the mount): `reply` gives the JSON, the others fail the call (`NoReply`, as on native); a call before the mount ended is not counted. `examples/ports_l3/specs/ports.web.verdict` is gone: ports.scm has one golden for web and native |
| Hooks that miss | `testPorts.install(app)`, after the mount, gives `ok` or why a hook found nothing to hook, which the runner gives as the spec's `error` line (no step runs): "the port hooks found no port map" (no Map set `boink.focus` first: runtime.js changed its first port), "... no fire export" (no wasm instance with `fire`), "... no port-call map" (`app.onPortCall` set no Map). So a runtime.js change fails every port spec loudly instead of a send count of 0. At a `reload` the runner installs the new page's hooks again: its sends and port-call places start again from 1, as the page does, and so do the task failure counts (the page's lists are new) |
| With `resub` | A spec with a port step and `(host resub)` is refused on the web (`Step.port_refusal`, the first port step's `error` line): test-ports.js and test-resub.js both wrap the wasm exports at `WebAssembly.instantiate`, and the outer hook does not take the inner one's copy, so one of them would run unhooked (`resub` finds no hook, or `emit-port` counts no fire). Put the two in two specs. Native and the other runners keep such a spec |
| Task failures | `(expect-no-task-errors)` and `(expect-task-error "TEXT")`: the task failures since the last task check (the runner keeps the counts) are none, or exactly one, which is TEXT. A failure is the check host's `app.taskFailures` entry, "PATH: ERROR" (an abandoned task's too: `stubborn: abandoned`); `app.taskErrors` may not grow either. Native refuses both ("the native runner keeps no task failures"); the desktop and DVUI drivers do not read them yet |
| Running tasks | `expect-tasks` stays refused on the web, with a new reason: it names task nodes ("name key", `TestHost.tasks`), and the web host keeps no such list; `app.tasks()` is a count of running tasks. The web runner reads that count as the host line `(host expect running N)`, the task layer's line on the desktop and DVUI hosts (`Step.web_host`; `until` repeats it) |
| Timeouts | test-clock.js also takes setTimeout with a delay above 0 (`ctx.after!`, `debounce!`, task sleeps, request and receive time limits): it fires at an `advance` (after the intervals of the same time) or in an `until`, which moves the clock with the real time. A delay of 0 stays real. A task's next sleep starts when it resumes, after the step that ended its last one, so two sleeps in a row take two `advance`s. The runner's own waits in the page use `testClock.realTimeout` |
| Specs | `examples/ports_l3/specs/ports.scm` (now also web), `debounce/specs/debounce.scm` (native and web), `await/specs/await.scm`, `search/specs/search.scm`, `structured/specs/structured.scm`, `sockets/specs/sockets.scm` (web; real requests and sockets only in bounded `until`s, the server's socket log through `expect-body-has "/ws/log"`), `tasks/specs/tasks_port.scm` (native and web). tests/e2e keeps `sockets_l3_test.roc` cut to `app.sockets()` and `chat_l3_test.roc` whole (a POST to /ws/kick, `app.sockets()`) until RT1i |
| Mutants (`spec-web-mutants-1` to `-3`) | Runner: `(host expect running N)` that reads no tasks (`await` step 3). Served (the page scripts on the mutant server): the port hooks that record no send (`ports` step 1, `expect-port-sent`), send no message (`emit-port`), answer no port call (`tasks_port`, `expect-text`); runtime.js whose first port is another (`boink.focus-moved`), killed by the `error` line "the port hooks found no port map"; the test clock whose timeouts never fire (`debounce`, `expect-text`). App: `examples/ports_l3/app.roc` that sends no level (`expect-port-sent`), `examples/search_l3/app.roc` whose failed request does not fail its task (`until` of `expect-task-error`) and whose click task crashes at the third click (`expect-no-task-errors`). `served_mutant` takes a check `error:TEXT` for a mutant killed by the runner's `error` line |
| Release | 0 B: test-only page scripts, the dev server and the runner |

### 6.16 Built (SP5g): the debug check's lines on the web runner

| Part | What it does |
|---|---|
| `expect-promise "LINE"` | Reads `app.promises` (the check host's broken-promise lines, runtime.js `checkPromises` and `checkNesting`). The lines after the ones claimed so far must be exactly one, LINE; it is then claimed. Failures: no new line, the line is another, N new lines |
| `expect-law-fail "render R, live DOM D"` | Reads `app.law.first` (the canonical HTML of the static render, `want`, and of the live DOM, `got`, at the law's first failure): the two cut to where they differ (common prefix and suffix off), widened to whole tags and text runs (back to a `>`, on to a `<`). `render y=1, live DOM y=0` is a stale text; `render <li>q2</li>, live DOM ` an item the DOM lacks. It then claims the law. A law that holds fails the step, with its check count |
| Claims and `expect-law` | The claims live in the page (`window.__specClaim`: lines claimed, law claimed), so a `reload` starts them again with `app.promises`. `expect-law` reads only the lines no `expect-promise` claimed, and the law only until `expect-law-fail` claimed it (a stale node stays stale: each later check fails again). The `expect-react` checkpoint (17) reads the law and the lines the same way (`checkpoint!`); keys.scm and scope.scm end with one after a claim. Without the two steps both are as before |
| After `expect-law-fail` | The page's law is known broken: later `expect-law` and checkpoints check only new broken promises. A spec that needs the law again reloads (the claim is per page) |
| Other runners | Native refuses both ("TestHost has no debug check: its broken promises and the render law's first failure are the check host's (web)"); the desktop, DVUI, DVUI walk and macOS drivers do not read them (`Step.refusal`'s lists), so they refuse with "does not read it yet" / "does not read it" |
| Specs | `examples/promises_l3/specs/` (keys, items, shape, scope, capture: one per kind of promise, each on a fresh page, so each law failure is its spec's first) and `examples/tables_l3/specs/tables.scm`; `(hosts web)`; run by spec-web-apps |
| Mutants (`spec-web-mutants-1` to `-4`) | Host (runtime.js on the second server): the report of the debug check never read (`keys` at `expect-promise`), the law never failing (`scope` at `expect-law-fail`). Runner: the checkpoint that reads the claimed lines and law (`keys` at `expect-react`) |
| Release | 0 B: the runner and the specs only; runtime.js unchanged |

### 6.17 Built (SP5f): picked files, saves, `pointer-up` and `drag` on the web

| Part | What it does |
|---|---|
| `files LOC "NAME"...` | The setup's `(file "NAME" "TYPE" "TEXT")` items by name, set on a file input as a user's pick: roc-playwright's `set_input_files!` (Playwright `setInputFiles`, with in-memory buffers; the page gets `input` and `change`). The input is found by the runner's selector (`#app >> ...`), and an element that is not a file input fails the step (Playwright's message). A name the setup lacks is a parse error, as for every runner |
| `drop LOC "NAME"...` | A synthetic drop at the element's middle (`Missing.drop!`): `dragenter`, `dragover` and `drop`, each a `DragEvent` whose `DataTransfer` holds the files as `File`s. A synthetic event has no default action, so on a file input whose `drop` was not canceled the runner does what Chromium does for a file dropped there: the input takes the files and fires `input` and `change`, so the app's `on_file` handler gets the first. runtime.js reads files only from a file input's `change` (a `files` event on a web `drop-zone` does not exist), so a web `drop` spec drops on a file input. Native takes a `drop` on a `<drop-zone>` (the macOS vocabulary: its `files` event) and, since SP5f2, on a file input as the web does: the input's `drop` handlers, then its `change` with the first file. No handler can cancel a drop (runtime.js calls `preventDefault` only for `submit` and the key subscriptions), so neither runner has a canceled drop. `tests/spec/specs/steps.scm` drops on and picks at `spec_page.roc`'s file input, which counts its `drop` events (native and web) |
| `expect-saved "NAME" "TEXT"` | runtime.js saves (`Ctx.save_file!`, `save_copy!`, kind 82) as a click on an `<a download>` whose `href` is a `blob:` URL. roc-playwright has no download event (Playwright `page.on('download')`), so the runner installs a saves hook in the page after each load of a spec with `expect-saved` (`Missing.saves!`): it keeps each `Blob` given to `URL.createObjectURL` by its URL and takes such a click, recording the name and the blob and starting no download, as the macOS test host records a save with no save panel. The step compares the bytes of the last save to NAME with TEXT ("no save to ...; saved: ..." or "NAME has ..." otherwise, as native). The hook is the runner's script, so a release page has 0 B of it; the app's save path (kind 82, the anchor, the URL) is runtime.js's own |
| `pointer-up LOC` | New core step: a `pointerup` at the element's middle with no rest of a click, as `pointer-down` (web: a synthetic `PointerEvent`; native: the `pointerup` handler with the same data). The desktop and DVUI drivers do not read it (`Step.not_yet`: "the desktop driver does not read it yet"); the macOS runner reads it (6.21). `tests/spec/spec_page.roc`'s pad counts its downs and ups (steps.scm, native and web) |
| `drag LOC FX FY TX TY` | The host step of the desktop harness (fractions of the element's box, which may lie outside it) now also runs on the web, in `(only web ...)` or `(only blitz web ...)`: Playwright's mouse, a move to the start, a press, four moves, a release (`Missing.drag!`), so the page gets trusted pointer events. Native, DVUI and macOS keep refusing it ("a host step of another runner", "the DVUI driver does not read it yet", "the macOS runner does not read it") |
| Specs | `examples/upload_l3/specs/upload.scm` (web: pick, digest, POST /upload, `digest!`, two saves, a drop; the app gained `save_copy!` and `save_file!` buttons), `examples/tasks_l3/specs/tasks.scm` (web: two waits at once, 40 tasks, row tasks with a moved and a dropped row, the stack overflow (`expect-task-error "task: RuntimeError: unreachable"`), the digests, a picked file's digest, `current_url!`; the sleeps on the test clock, the request and digests in bounded `until`s, `(host expect running N)` for `app.tasks()`), `examples/widgets_l3/specs/widgets.scm` (web: the select, menu, toast, dialog, slider, colour picker, tree and table of tests/e2e/widgets_test.roc, the fades ended by `advance 150`, the drags with `drag`, a press with no release ended by `pointer-up` on the drag layer). tests/e2e keeps `tasks_l3_test.roc` cut to the reads no step has (`app.waiting()`, `app.saved()`, `app.dropped()`, `stack_canary_ok`, and `now!` against the real time) until RT1i; `upload_test.roc` and `widgets_test.roc` are gone. Dropped with the move: widgets_test's check of the resized cell's width (`getBoundingClientRect`; the spec checks `aria-valuenow` 117 and has no width step outside `expect-rect`) |
| Mutants (`spec-web-mutants-1` to `-3`) | Runner: `files` that sets no file (`upload` step 3), `drop` whose `DataTransfer` holds no file (`upload` step 15), `expect-saved` that reads no bytes (`upload` step 11), `pointer-up` that sends nothing (`steps` step 17), `drag` that does not move (`widgets` step 80). 43 web mutants in all, in three parts of 220 to 237 s (6.12) |
| Release | 0 B: the runner, its page scripts and the specs; `examples/upload_l3/app.roc` is no size-recorded app |

### 6.18 Built (JF3): a held boot, and hydration's repairs on the web

Hydration repairs what differs, checks the attributes of adopted elements and keeps what the user did to the form controls before the boot (docs/BOINK_CONSOLIDATE.md JF3, HY1, RD1b; docs/RECIPES.md recipe 3). A spec of it acts on the page before the runtime starts: it holds the boot, fills a field, checks a box or changes the server's nodes, then lets the runtime start.

| Part | What it does |
|---|---|
| The hold | `platforms/web/www/test-hold.js`, which serve.mjs puts in a page, before its scripts, only when the page URL has `hold` (`(setup (page "/hydrate_repair/?hold"))`). It makes `WebAssembly.compile` wait for `window.boinkHold`, a promise, so runtime.js's `mount` waits after the page loaded and before it reads the server's nodes. runtime.js has no code for it, and a release page never loads it: 0 B. The open of a held page (`open!`, `mounted!`) waits for the load and the hold (`testHold.held`) in place of the mount |
| `(host release-boot)` | `testHold.release()`, then the wait for the mount as in 6.1. A page without the hold fails with "the page has no boot hold" |
| `(host page-script "NAME")` | Runs `window.pageScripts[NAME]()`, a script of the example's page: it changes the server's nodes as an extension, a translator or another server could (a foreign element, a comment, an extra row, an attribute, a removed region marker). A page without that script fails with "the page has no script NAME" |
| `(host expect-repairs N)` | The number of the repair lines of hydration that a check page prints (M7, `platforms/web/www/check-repairs.js`, which serve.mjs puts in every page; `boink: hydration repaired KIND TAG at PATH`), the `…and N more` line counted as N, among the page's console lines that the hold keeps (`testHold.lines`) |
| `(host expect-log "TEXT")` | A console line of the page is TEXT, exactly; else the step fails with the `boink:` lines it has |
| Other steps before `release-boot` | `fill`, `check`, `select-option`, `click`, `focus`, `blur`, `mark-node` and `(host expect selection ...)` act on the server's nodes with no app; an action's clock sync finds no test clock (a served page) and does nothing |
| Lines | Host lines of the web runner (`Step.web_host`), in `(only web ...)`, as JF1's (18); every other runner refuses them as a host line of another runner |
| Specs | `examples/hydrate_repair_l3/specs/hydr_*.scm` and `examples/hydrate_await_l3/specs/hydr_await_shift.scm` (an await region; a page of its own, since its settle changes the nodes that `expect-hydrated` compares) (web only, served by spec-web as the other served specs): every case of the behaviour text of JF3 (the matching, the foreign nodes, rebuilt and created nodes, the root, the region markers, the attributes, and each kind of dirty control). Two failing specs keep a golden each, to kill the runner mutants: `hydr_check_repairs` (`expect-repairs 1` on a page with none), `hydr_check_log` (a line with another place) |
| Mutants | Runner: `release-boot` that releases nothing, `page-script` that runs nothing, `expect-repairs` that ignores its count, `expect-log` that ignores its text, the open that waits for the mount of a held page. Served runtime.js mutants: one per rule (M2, M3, M5, M7, M9 four times, A1, A2, J0, J1, J2 twice, J5, J6, J7), RD1c's (a missing element rebuilt from the next one, killed by `examples/hydrate_l3/specs/hydrate_mangle.scm`), and HT1's (a template's content: the adopted and the rebuilt template in runtime.js, the repair line's path in check-repairs.js), each killed at the failing step of its spec (scripts/spec-web.sh lists them) |
| Release | `scripts/hold-check.sh` (run by `spec-web`): the files the release flavor is made of (runtime.js and the sources of the release wasm) are byte-identical without the hold's lines (`boinkHold`, `testHold`), so the release runtime.js and wasm are the same with and without it; a mutant that puts `await window.boinkHold` in runtime.js's `mount` fails it (`spec-web-mutants`) |

#### Router host lines (F1)

The web host lines of `router_fragment.scm` and `router_transitions.scm` (`platforms/web/www/router.js`, the app `tests/spec/router/app.roc`). The page's `requestAnimationFrame` is the test clock's, so the second restore of a Back runs at the next `advance`.

| Line | What it does |
|---|---|
| `(host watch-rejections)`, `(host expect-rejections N)` | The page counts its `unhandledrejection` events from the first line on; the second waits 500 ms, then compares the count with N (`some`: at least one) |
| `(host back-fast N)` | N calls of `history.back()` in one task |
| `(host hide SEL)`, `(host show SEL)` | `display: none` on an element, and back: the page that lays out late |
| `(host break-scroll)` | `window.scrollTo` throws: a failure inside the router's view transition callback |
| `(host smooth)`, `(host click-smooth SEL Y)` | `scroll-behavior: smooth` on the page; a click that fails when the page is already at Y or below when the click returns (the move is the browser's smooth scroll) |
| `(host set-hash FRAGMENT)` | `location.hash = FRAGMENT`: an address typed |

### 6.19 Raw text (RX1)

The HTML parser reads the content of a raw text element (`style`, `script`, by the ASCII-lowercased name, in HTML) as one text node. Every reader holds to one rule, which the specs `tests/spec/specs/raw_text.scm` (the texts; native, Blitz) and `raw_text_web.scm` (what the stylesheets do, as the web runner reads no text of a `style` or `script`; web, Blitz) keep equal:

| Children | The element's text |
|---|---|
| Static text only | The texts in order, each left out when it would end the element with the text before it (`</style`, `</script` in any case, `<!--` in a `script`) |
| Text, with a hole among them | One text node: the texts in order, with nothing added; left out whole when it would end the element |
| Any other child (an element, a slot) | None: the view stops (`View.raw_hole`), and the engine refuses the template |

| Reader | Where |
|---|---|
| The engine, HTML output (web, Blitz) | `hostlib/engine/compile.zig` `rawGroup` (one anchor, a hole group), `engine.zig` `writeRaw` (one text write; `writeHole` checks it) |
| The static render | `packages/core/View.roc` `raw_hole`, `raw_join`, `render_at` |
| The test host (native runner) | `packages/core/TestHost.roc` `printed_in`, `dom_of` |
| The DVUI dump (its law) | `platforms/dvui/host/tree.zig` `dumpNode` |

boink does not make a hole in a `style` or `script`: `{v}` there is static text (schema `raw_content`).

### 6.20 Built (RD1a): a page without JSPI

An app with tasks needs JSPI on the web; an app without tasks does not (docs/BOINK_SIGNALS.md 5.3, docs/BOINK_CONSOLIDATE.md RD1a).

| Part | What it does |
|---|---|
| The hook | `platforms/web/www/test-nojspi.js`, which serve.mjs puts in a page, before its scripts, only when the page URL has `nojspi` (`(setup (page "/counter/?nojspi"))`). It deletes `WebAssembly.Suspending` and `WebAssembly.promising` before runtime.js is evaluated |
| `(host expect jspi present\|absent)` | Whether the page has both JSPI functions |
| The open | The wait for the mount (6.1) also ends at a page whose `mount` called `onFatal` (`testFatals`), so a refused app is opened and `(host expect fatal TEXT)` reads its error |
| Specs | `tests/spec/specs/nojspi_tasks.scm` (`examples/tasks_l3/app.roc`: the refusal, no view), `tests/spec/specs/nojspi_plain.scm` (the counter starts and works), `examples/hydrate_await_l3/specs/nojspi_ssr.scm` (the refusal keeps the server's render); with JSPI, `examples/tasks_l3/specs/tasks.scm` (spec-web-apps) |
| Mutants | Runner: the open that does not stop at `onFatal` (`nojspi_tasks.scm`). Served runtime.js mutants: no refusal, a refusal for every app, `onFatal` not called, each killed at the failing step of its spec (scripts/spec-web.sh lists them) |
| Release | 0 B for the hook: runtime.js has no code for it, and `scripts/hold-check.sh` (run by `spec-web`) checks that the release flavor's files do not name `testNoJspi` |

### 6.21 Built (EV4): pointer steps and options

The pointer steps send the typed events of `core.Input` (docs/GUIDE.md "Events"). The native runner reads all of them; every other runner refuses a pointer option and the steps `context-click`, `long-press` and `pointer-cancel` (`Step.refusal`) until its host sends the pointer data.

| Step | What the native runner does |
|---|---|
| `click LOC`, `pointer-down`, `pointer-up`, `pointer-move`, `pointer-cancel`, `wheel LOC DY` | The options follow the locator, in any order, each once: `:button primary\|middle\|secondary\|back\|forward`, `:mods "Primary+Shift"` (`Primary`, `Control`, `Alt`, `Shift`, `Meta`), `:kind mouse\|pen\|touch`, `:pressure 0.5`, `:id N`, `:clicks N` (`click`), `:zoom` (`wheel`). The defaults are the plain step: the primary button, no modifier, a mouse (pointer id 1, a pen 2, a finger 3). A line carries only the options that are not the default |
| `click` | The pointer moves onto the element (the hover chain, none for a finger), `pointerdown`, the focus moves, `pointerup`, then `click`; another `:button` gives its `auxclick` (and `contextmenu` for `secondary`) in place of `click`. A toggle's click is in the order of G4 to G6: `input` and `change` handlers, then the `click` handlers on its path (the ones around an element the change removed still run); a `\|prevent` click handler on the path cancels the toggle (G5); a click on a label is the click of its field, once |
| `context-click LOC` | `pointerdown`, `contextmenu`, `pointerup`, `auxclick` of the secondary button |
| `long-press LOC [:ms N]` | A finger held for N ms (500) of virtual time: `pointerdown`, the clock runs, at 500 ms the `contextmenu` of a long press and `pointerup`, no click; a shorter hold is a tap and clicks |
| `pointer-move` | The hover chain: `hover` false on the elements the pointer left, innermost first, then true on the ones it entered, outermost first (the event does not bubble), then `pointermove`. A finger, and a pointer captured by `\|capture`, move no chain |
| `pointer-down`, `pointer-up`, `pointer-cancel` | A pointer that went down on an element with `onpointerdown\|capture` on its path sends its moves, its up and its cancel to that element wherever the step points, until the up or the cancel (G7) |
| `wheel` | The `wheel` event with `dy` CSS px, `zoom` and the modifiers |

The native runner has no layout: every element is a box of 100 x 100 CSS px at the origin and the point is its centre, so `x`, `y` and `local` are nominal; `time` is the virtual clock. A spec that compares coordinates runs on the hosts with a layout. `tests/spec/specs/pointer.scm` and `pointer_values.scm` (the template `tests/spec/pointer_tpl`) run on `native`.

The macOS runner (EV7) reads the same options and steps for a mouse and a pen: `:kind touch` and `long-press` are refused (`Step.refusal`: a Mac has no touch screen). It sends what the host's event monitor sends (`platforms/macos/host/Pointer.swift`; the Linux test host's twin is its section "Pointer events"): `pointerdown` from the target up (a handler with `|stop` ends the walk), a secondary press also `contextmenu`, `pointerup`, then `click` (`auxclick` for another button) on the common ancestor of the press and the release; a captured pointer's moves, release and cancel go to the capturing element; `press "Escape"` or `ctx.unlock_pointer!()` ends a `|lock`; a control (button, checkbox) acts when the pointer goes up on it, before `pointerup` and the click of the elements around it (G4). `Control` is the secondary modifier and `Primary` and `Meta` Command, as on a Mac. The Linux test host has the nominal box of the native runner; the Swift test host the real boxes. `examples/macos/pointer/specs/pointer.scm` runs on `macos`; `scripts/spec-macos.sh` runs its two mutants of the Linux test host (`BOINK_LINUX_MUTANT=click-before-action`, `capture-ignored`).

### 6.22 Built (F5): stubs that wait, streams, and `expect-request`

A task's request (`Http`, `Io` kind 1) is answered from the last `stub-http` for its URL when the task makes it. Three options and one step let a spec test order, cancellation and streams on the test clock.

| Form | Meaning |
|---|---|
| `(stub-http "label" :url "/a" :status 200 :body "x" :after 500)` | The answer comes 500 ms of virtual time after the request. The task waits: `advance` carries the clock, and the answers arrive in the order of their times, not of the requests (two searches, the second with the shorter `:after`, show the second answer first). What the task wrote before the request is made once, at the request; the rest of the task, and its end, run when the time comes, against the stubs then staged (a spec can stage the next answer of a URL, a 200 after a 503, before the clock reaches the retry) |
| `(stub-http "label" :url "/s" :status 200 :after 50 :chunks ("one" "two") :every 20)` | A stream (`Http.open!`, `Io` kinds 105 and 106): the head after `:after` ms, each chunk `:every` ms after the one before, then the end. `:chunks` replaces `:body` (a request that is not a stream gets the chunks joined); `:every` needs `:chunks`. `stub-http-reject` for the stub's label fails the head |
| `(expect-request :url "/a" :method "POST" [:header ("name" "value")]... [:body "text"] [:count N])` | The requests the app's tasks have sent, whether answered or still waiting, that match: the URL and the method exactly, each `:header` (the name in any case, the value exactly; the host's own `boink-` lines are not headers), the body when given. Their number must be N, 1 if `:count` is left out (`:count 0` checks that a request was not sent) |

On a line: `stub-http "label" "/a" 200 "x" ["k" "v"]... [:after N] [:every N] [:chunks K "a" "b"]` and `expect-request :url "/a" :method POST [:header "k" "v"]... [:body "text"] [:count N]`.

The native runner runs a task that waits again from its start with the answers it got (the log of its waits), and does not repeat the writes it made, so a task with side effects other than writes through `Io`, or a child task started before a wait, is started again; a spec that needs those uses an `:after` of 0. Only the native runner reads these (Blitz and DVUI answer requests on their task layers by routes).

The web runner answers the same stubs in the page. A spec that has a stub step, `expect-request`, `run-effect` or `expect-pending-effects` opens its page with `http`, so serve.mjs puts `platforms/web/www/test-http.js` in it (a served `(page ...)` has no hook and the runner refuses these steps there). The hook wraps `fetch`, so every request of the app's tasks goes through it:

| What | On web |
|---|---|
| A request with a stub | The last `stub-http` for the URL (the string the app gave) answers it, read when the request is made; a `stub-http-reject` for that stub's label or the URL rejects it. The answer comes at once, or `:after` ms of the test clock later (`advance` carries it, as on native); a canceled request is not answered. A request no stub names goes to the network, as before (the dev server's `/echo`, `/slow`) |
| `stub-http-reject :kind network` | The `fetch` fails with a `TypeError` (the app's `Network` problem with the stub's detail) |
| `stub-http-reject :kind timeout` | The time limit the app set for the request (`runtime.js` sets one timer just before `fetch`) fires at once, so the app sees its own `Timeout`; an app that set no limit gets a network failure |
| `expect-request` | The requests the page sent, a request with no stub included: the URL and the method exactly, each `:header` (name in any case, value exactly), the body as UTF-8 text when given; the host's `boink-` directive lines are not sent as headers, so they never match |
| `run-effect N`, `expect-pending-effects N` | A request that a stub names is an effect, numbered in send order from 1 (an unstubbed request is not one). It is pending while its `:after` has not passed. `run-effect N` answers it now, whatever its `:after`; it fails for an effect that was answered, canceled or never sent. There is no request that waits for `run-effect` alone: on web, as on native, a task's request is answered at the stub's time |
| `:chunks`, `:every` | A transfer's reads (`Http.open!`, `Io` kinds 105 to 109): native, wait kinds 205 and 206; web, a body stream from test-http.js that stream.js reads on the test clock (a whole read gets the chunks joined at once); `tests/spec/specs/fetch_stream.scm` runs on both |

A reload loads the page again: its stubs and the requests it kept are gone. `tests/spec/specs/fetch_stub.scm`, `form_task.scm` and `examples/fetch_l3/specs/fetch.scm` run on the web runner; the runner's mutants are an `expect-request` that always expects one request, a stub that ignores `:after` and a header match that ignores the value.


## 7. Desktop and DVUI

| Today | `.scm` |
|---|---|
| `click SEL @n`, `type SEL "t"`, `toggle`, `submit`, `key K` | `click`, `fill`, `check`, `submit`, `press` with `(css SEL :nth n)` |
| `expect text/value/checked/attr/count/focus/visible/hidden` | the core checks |
| `expect law`, `expect calls`, `expect blocks`, `tasks` | Boink checks |
| `size`, `scheme`, `motion`, `ime`, `wheel`, `drag`, `pointer`, `rects`, `screenshot`, `delta`, `bench`, `labels`, `dev save` | in `(only blitz ...)` or `(only dvui ...)` |
| Task layer (`sim`, `route`, `ws`, `file`, `advance`) | `stub-http`, `run-effect`, `advance`; the rest in `only` |
| `.expected` parity files | The verdict lines of each runner; equal across runners for core steps |

DVUI renders `window`, `row`, `button`, `label`, not HTML. Role locators reach both through the a11y roles the DVUI and desktop hosts give AccessKit [inferred from `tests/dvui/a11y`, `tests/blitz/a11y`]; a CSS locator is per vocabulary, so a spec that uses one runs only on the hosts of that vocabulary (the parser knows it from `(setup (app ...))`).

## 8. Migration

| Order | What | Stays as a Roc or JS program |
|---|---|---|
| 1 | The first spec: counter, on all four runners | - |
| 2 | Parity scripts (53): already shared; convert mechanically | - |
| 3 | DVUI scripts (56) and desktop task scripts: a converter `tests/spec/from_txt.roc` writes `.scm`; the `.txt` files go in the same commit | `--boink-seeds` goldens stay as data |
| 4 | Desktop harness scripts (m2 to m5, dev, sets): same converter; host steps go in `only` | Rect and pixel goldens stay as files the steps name |
| 5 | Web e2e (53): one test at a time, each a spec beside its app | `jsbench_l3_test`, `biglist_l3_test` (timing), `stress_l3_test` (heap cycles; becomes a soak spec in SP6), the alloc recording mode (`ALLOC_RECORD`) |

## 9. Walks and soak

| Part | Design |
|---|---|
| Generator | From a seed: each step picks a live, enabled element with a handler (click, input, change, submit) or a pending effect (answer it from the app's specs' stubs, or a 503), or a tick. Text from a fixed pool and the values the specs type into that control. As DVUI's `monkey` today [source] `script.zig:463` |
| Start | The setup and steps of a spec, then the walk (`--walk SEED STEPS`, on every runner that has a driver: native, desktop, DVUI; the web runner later) |
| Invariants per step | Render law; no crash; the engine and tree checks; `expect-calls` not checked (no model of the app) |
| At the end | Unmount: no live Roc allocation, no live block or subscription |
| Limits | `STEPS` at most 10,000 (as `--boink-monkey`), a time limit per run of 60 s in gates, the machine's memory cap |
| Gates | Walks: seeds 0 to 9, 200 steps, each app with specs. Soak: 10,000 steps, one seed, by hand or nightly; it also checks that live heap bytes come back to the start value after each add and remove cycle (`stress_l3_test` today) |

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
| SP1 | Native runner: `TestHost.dom`, `Dom.roc` (roles, names, visibility), input state, stubs, virtual time; the first spec `examples/counter_l3/specs/counter.scm` | `packages/core/TestHost.roc`, `packages/spec/` | desktop session | The counter spec passes in `roc test`; a mutant (no `+1`) fails it | SP0 |
| SP2 (done, 6.1) | Web runner `tests/spec/web.roc`, `Missing.roc`, manual timer mode in the check host | `tests/spec/`, `platforms/web/www/runtime.js`, `scripts/spec-web.sh` | boink session | Counter spec passes; each locator kind checked once; verdict lines equal SP1's | SP1, after M1 (`runtime.js` held) |
| SP2c (done, 6.1) | The test clock out of `runtime.js` into the test-only `platforms/web/www/test-clock.js`, which `serve.mjs` gives only to a page URL with `manual-time`. Rule: test-only code costs a release build nothing, as `platforms/spec` | `platforms/web/www/`, `tests/spec/web.roc`, `scripts/spec-web.sh` | boink session | `runtime.js` back to its size before SP2 (82,122 B, Brotli 22,847 B); verdict lines still equal; a mutant with no test clock fails | SP2 |
| SP3 (done, 6.2), SP3b (done, 6.3) | Desktop and DVUI read the canonical lines; one verb per step | `uiscript.rs`, `script.rs`, `platforms/dvui/host/script.zig`, `scripts/blitz.sh`, `build.zig` | desktop session | Counter spec on desktop and DVUI; the four verdict files equal (first gate); old `.txt` suites still pass | SP0 |
| SP4 | Migrate parity, DVUI and desktop scripts (converter, then delete `.txt`); `parity.mjs` goes | `tests/parity`, `tests/dvui`, `tests/blitz`, `tests/spec/from_txt.roc` | desktop session | Same pass set; `expect calls` lines equal; blitz-test-1, blitz-test-2 and DVUI time not over +10 % | SP3 |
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
| SP1 [C] | Native runner on TestHost: `TestHost.dom`, roles and names, input state, stubs, virtual time; `examples/counter_l3/specs/counter.scm` | `packages/core/TestHost.roc`, `packages/spec/` | Counter spec passes; a mutant fails it | SP0 |
| SP2 | Web runner on `roc-playwright` (`tests/spec/web.roc`), `Missing.roc`, manual timer mode | `tests/spec/`, `platforms/web/www/runtime.js` | Verdict lines equal SP1's | SP1, M1 |
| SP3 | Desktop and DVUI drivers read canonical step lines | `uiscript.rs`, `script.rs`, `platforms/dvui/host/script.zig`, `scripts/blitz.sh`, `build.zig` | Counter spec equal on all four runners | SP0 |
| SP4 | Migrate parity, DVUI and desktop `.txt` scripts; remove `parity.mjs` | `tests/parity`, `tests/dvui`, `tests/blitz` | Same pass set; calls equal; time at most +10 % | SP3 |
| SP5 | Migrate the web e2e tests to specs beside their apps | `tests/e2e`, `examples/*/specs` | Same tests pass; e2e web at most 300 s; native under 60 s | SP2 |
| SP6 | Walks `--walk SEED STEPS` (native, desktop, DVUI) and a soak spec | runners, `scripts/ci.sh` | Seeds 0 to 9 x 200 steps under 120 s; planted engine fault found | SP4, SP5 |
| FZ1 [E] | Keyed plan and LIS against a model, seeded loop | `hostlib/engine/keyed_fuzz_test.zig` | 3 planted mutants killed; under 2 s | - |
| FZ2 [E] | H3 read pages against a no-cache model | `hostlib/engine/compile_pages_test.zig` | 3 planted mutants killed; under 2 s | H3.1 |
| FZ3 | Keyed apply: TestHost against the DVUI engine-only driver | `tests/dvui/`, `packages/spec/` | 500 sequences equal; `reconcile` mutant killed | SP3, FZ1 |
```

Place in 6.1: FZ1 at "any" (no held file except `hostlib/engine` during A4 to A10: after A10). SP0 and SP1 at "any" (new package; SP1 touches `packages/core/TestHost.roc`, held by A4 to A10, so after A10). SP2 after M1. SP3 to SP6 after X3 and before H0 to H3, so the H steps gate on specs. FZ2 with H3.1; FZ3 after SP3.

## 16. Native effects: a recording test `Ctx` (SP1b)

Design, 2026-11-26, read against the tree at `9252006`; for SP1b of `docs/BOINK_CONSOLIDATE.md`. It lifts the SP1 finding of section 5: a step that reaches a `Ctx` handler fails, `stub-http` only stages a stub, task nodes do not run, and `run-effect`, `answer-port`, `expect-port-sent` are refused for `native`. Evidence labels as in `docs/BOINK_TASK_WRITES.md`: [source], [checked] (compiled or run), [measured], [inferred]. Prototype: the worktree `.tmp/wt-sp1b-proto` (not tracked source), output in `.tmp/sp1b/`.

### 16.1 What blocks a pure test `Ctx`

| # | Fact | Evidence |
|---|---|---|
| 1 | A handler with a `Ctx` has the type `s, List(U64), U64, Str, Ctx(s) => s`: effectful, whatever the `Ctx` holds | [source] `packages/core/Ctx.roc:64` (`Act`) |
| 2 | `roc test` refuses an effect in an `expect`: "This expect performs an effect while evaluating its condition" | [checked] `.tmp/sp1b/eff_expect.roc` |
| 3 | So no `Ctx` lets a `Ctx` handler run inside `roc test`. A pure `Ctx` needs a pure `Act`, and the web `Ctx` fields call hosted functions, which are effectful by rule | [source] `platforms/web/main.roc:85-125`; Roc rule "hosted function must be effectful" |
| 4 | Every send returns `{}` (`send!`, `say!`), a lambda cannot reassign a `var`, and Roc has no cell. So even in an effectful program, a recorder made in Roc alone cannot hand what it saw back to the runner | [source] `Ctx.roc:17-22`; Roc rule "var reassigned in a lambda" |
| 5 | A host can be the cell: a hosted function may take and give `Box(a)` (the web host keeps boxed replies and `Task.take!` gives back a box today) | [source] `platforms/web/Host.roc` (`take! : U64 => Box(({} -> a))`) |

So "pure" is the wrong word for what is possible: the test `Ctx` is an ordinary `Ctx` whose fields record into a cell, the runner that uses it is effectful, and the cell lives in a test-only host. Two consequences: effect steps run in a built program, not in `roc test`; and that program needs a host with a cell (two hosted functions).

### 16.2 Decision

| Part | Decision |
|---|---|
| Where effect specs run | A new test-only platform `platforms/spec/`: the web platform's `requires` (`Model`, `init!`, `view`), a native target (`x64glibc`, `output: Archive`, as the DVUI platform), and a host of about 80 lines of Zig: a cell of boxed Roc values per slot, stdout, and reading the spec files. No engine: the runner is TestHost |
| How an app gets there | `roc build --replace-dep ./platforms/web/main.roc ./platforms/spec/main.roc APP.roc`, the mechanism the web flavors use ([source] `scripts/roc-build-app.sh:75`). The app's source does not change; no release build names the spec platform |
| The recording `Ctx` | Core `TestHost.recorder`: a `Ctx(s)` whose `send!` and `say!` call a `record!` the runner gives, and whose `access!` is the runner's. Core `Ctx`, `Io`, `Await` and `View` do not change |
| The runner | `packages/spec`: `Native.run!` (effectful) beside `Native.check` (pure, unchanged). Both use one step function; `run!` adds the effect layer of 16.5 |
| `roc test` | Stays: `Native.check` runs the specs with no effect step in an `expect` (counter today). A spec with an effect step runs under `Native.run!` only |
| Tasks | Run to their end when they start, with answers staged before (the limit of section 5 is kept; `only` blocks for interleaving, Q1) |

### 16.3 The core change

| Module | Change | Release |
|---|---|---|
| `packages/core/TestHost.roc` | `Sent(s)`, `recorder`, `dispatch_with!`, `reply` (16.4). `dispatch` keeps refusing a `Ctx` handler (`NeedsCtx`), so `Native.check` stays pure | Not reachable from any app's release build: 0 B [measured, 16.8] |
| `packages/core/Ctx.roc`, `Io.roc`, `Await.roc`, `View.roc` | None | 0 B |
| `packages/spec/Native.roc` | `Native.run!`, the pending-effect state and the effect steps (16.5); `Step.refusal` drops the native refusals of `run-effect`, `answer-port`, `expect-port-sent` for `run!` (they stay refused for `check`) | Test code |
| `platforms/spec/` (new) | `main.roc` (the cell slots as a `Native.Cell`, `main_for_host!` reads the spec paths and prints verdict lines), `Host.roc` (`cell_put!`, `cell_take!`, `print!`, `read!`), `Task.roc` and `WebSocket.roc` with the web API (16.6), `host/main.zig` | Test code |
| `build.zig` | Step `spec-native`: per app with `specs/`, one `roc build --replace-dep`, one link, one run over the app's specs; then into `zig build test` | Test code |

Prototype [checked]: the four TestHost functions (40 lines, `.tmp/wt-sp1b-proto/packages/core/TestHost.roc`), the platform with a 3-function host (`.tmp/wt-sp1b-proto/platforms/spec/`), and an app with one `Ctx` handler that sends a GET, a port value, a URL push and an `Io` task (`.tmp/wt-sp1b-proto/examples/specproto.roc`, on `platforms/web/main.roc`). It built against the spec platform with `--replace-dep` in 0.8 s (`--opt=dev`, `--target=x64glibc`), linked with `zig build-exe host/main.zig specproto.a -lc`, and its run printed [checked, `.tmp/sp1b/specproto`]:

```
mount: <div><button>go</button>0 </div>
after handler: <div><button>go</button>1 </div>
sent: http GET /a
said: 6 out hi
said: 4 /x 
sent: task
after answers: <div><button>go</button>11 hello</div> law True
```

The handler ran natively and its write applied; the four sends came out of the cell in send order; the GET's reply applied with a staged body (`hello`); the `Io` task ran with `Await.scripted` and its `io.write!` reached the held TestHost through the recorder's `access!` (`n` 1 to 11); the render law holds after.

### 16.4 API

```roc
## packages/core/TestHost.roc

## What a recording Ctx saw: an effect with its reply, or a task (`Ctx.Send`, with
## the env of the handler that sent it); or an effect without a reply (`Ctx.say!`
## kind, a, b). It wraps `Ctx.Send`, so a new send case (AW1's `Settle`) needs no
## change here.
Sent(s) : [Sent(Ctx.Send(s), List(U64)), Said(U8, Str, Str)]

## A Ctx for tests: each send goes to `record!`, a task's model access to `access!`.
recorder : (TestHost.Sent(s) => {}), (U32, Out.Reply(s) => (s, List(U64))), List(U64) -> Ctx(s)

## `dispatch` that also runs the handlers that take a Ctx, each with `ctx_at(env)`.
dispatch_with! : TestHost(s), U64, Str, Str, (List(U64) -> Ctx(s)) => Try(TestHost(s), [NotModeled, NoNode])

## Apply a reply (an effect's answer, a task's write or end) with the env of its block.
reply : TestHost(s), Out.Reply(s), List(U64) -> TestHost(s)
```

```roc
## packages/spec/Native.roc

## The cell a platform gives the runner: the sends not yet taken, and the host
## while a task runs (a task's writes reach it through `access!`).
Cell(s) : {
	record! : TestHost.Sent(s) => {},
	drain! : {} => List(TestHost.Sent(s)),
	hold! : TestHost(s) => {},
	release! : {} => TestHost(s),
}

## Run `source` on `view`: `init` gets the recording Ctx (so sends of `init!` are
## seen), and every core step of 3.1 runs. The verdict lines of 3.4. Task nodes
## mount and do not start: a step that fails while one is mounted refuses
## the spec with one `error` line (NT1).
run! : Str, View(s), (Ctx(s) => s), Native.Cell(s) => Native.Report
```

The spec platform makes the `Cell` from two hosted functions on numbered slots, `cell_put! : U32, Box(a) => {}` and `cell_take! : U32 => Box(a)`, typed by the `Cell` record it builds (slot 0 `List(Sent(Model))`, slot 1 `TestHost(Model)`). The box type is unchecked across the host, as `Task.take!` today; the cell is private to `platforms/spec/main.roc`, which reads and writes each slot at one type.

### 16.5 How the runner uses it

After each step that can run app code (mount, every action, `navigate`, `advance`, `tick-interval`, `emit-port`, `run-effect`), the runner drains the cell and handles each send in order. A send of a handler is handled after the handler's write is applied, as the web host does.

| Send | Runner |
|---|---|
| `Sent(Reply(Http ...), env)`, `HttpFile` | A pending effect, numbered in send order (RS); waits for `run-effect` |
| `Sent(Reply(Timer(key, ms)), env)` | A timer due at clock + `ms`; a key replaces the pending timer with that key (`debounce!`); `ms` 0 (`now!`) is answered after the step with the virtual clock |
| `Sent(Reply(Call(kind, ..)), env)` | Answered after the step by kind (`TestHost.call_op` names it): 6 (`current_url!`) the location; 16 and 81 (`digest!`, `digest_file!`) from a stub with label `DIGEST` (Q2); any other kind 4 |
| `Sent(Task(task!), env)` | Run now to its end (below) |
| `Said(1, key)` (cancel) | Drops the pending timer with `key` (a task has already ended) |
| `Said(2, msg)` (log) | Kept for the failure reason |
| `Said(6, "boink.nav", command)` | A `Router` command, also kept in the outbox: `push`, `replace` and `load` move the location (`push` and `load` add a history entry and drop the forward ones), `go\nN` moves along the history (nothing past either end), `start`, `proceed` and `stay` are only recorded. The host's answer (`push\nINDEX\nURL`, `replace\nINDEX\nURL`, `pop\nINDEX\nURL`; none for `load`) waits and is delivered to the port `boink.nav` after the step, before the tasks it starts end, as its own step |
| `Said(6, name, value)` | The port outbox, for `expect-port-sent NAME K JSON` (the K-th send on `NAME`) |
| `Said(7/8, sel)`, `Said(9, sel, which)` | Dialog open state (visibility of the `<dialog>`), focus after the step (`expect-focused`) |
| `Said(10, ...)` (edit report) | Ignored: TestHost has no read sets |

| Step | Native meaning with the recorder |
|---|---|
| A step that reaches a `Ctx` handler | `TestHost.dispatch_with!` with `recorder(cell.record!, access!, env)` |
| `stub-http`, `stub-http-reject` | Staged (as SP1); a stub answers a request by URL |
| `run-effect N` | Pending effect N gets its stub as a `Ctx.Payload` (`status` 0 network error, 1 timeout), `TestHost.reply(h, reply(payload), env)`, then drain. No stub: `fail ... # no stub for GET /a`. A request made by a task (already answered at its start): `ok` when it was answered |
| `expect-pending-effects N` | The pending effects. Now a native core step |
| `advance MS` | As SP1 for `every`, then the due timers in due order, each replied and drained |
| `emit-port NAME JSON` | `dispatch_with!` on the `port` subscription (a `Ctx` port handler now runs) |
| `answer-port N ...` | Stages the answer of the N-th port call (`Await` kind 7). A task runs at its start, so the answer is staged before the step that starts it, as a stub |
| `expect-port-sent NAME K JSON` | The outbox |
| Task nodes | After a step, a `task` subscription node with an identity not seen before is a started node: `dispatch_with!` with event `task` gives its `Task` send. A node that left was canceled; it ran already |

Running a task: `cell.hold!(h)`; `end = task!(aw)`; `h = cell.release!({})`; `TestHost.reply(h, end, env)`; drain (child tasks run after their parent, in order). `aw` is an `Await` over the spec's staged answers: kind 1 by URL from the stubs, 2 (sleep) at once, 5 the virtual clock, 6 the location, 7 the next `answer-port`, and `100 + k` for `Io` kinds packed as `Io.of_task` reads them, with `Io.scripted`'s answers (0 gives status 7, so `pf.Task` combinators run children in order, [source] `platforms/web/Task.roc:45`; 13 gives canceled, so a `when!` that is not true at once ends the task). The runner's `access!(mode, r)`: release, then for mode 0 `TestHost.reply(h, r, env)`, for mode 1 keep `r` for the end of the task, for 2 nothing; hold again; give the part and env.

### 16.6 Fit with the task write-set plan (`docs/BOINK_TASK_WRITES.md`)

| Plan item | Fit |
|---|---|
| Writers (X2b, R2): a writer's write is `access!(mode + 256 * (k + 1), f)` | The recorder passes `access!` through unchanged. The runner reads `mode & 255` as the mode and `mode >> 8` as the writer. TestHost has no read sets, so every write refreshes all; the runner keeps the writer of each write, for a later check against `boink explain` (Q4) |
| Root writer (R6), `ctx.at(...).run!` wrappers (X2) | The wrapper builds the writers inside the task from the root `Io`; the send is still one `Task`. No runner change |
| Child tasks, `latest!` keys (R5, kind 17) | A child start is a send of the parent's `Ctx`, recorded and run after the parent; kind 17 answers `ok` |
| `{#await}` (AW1, `Ctx.Send` gains `Settle`) | `Sent` wraps `Ctx.Send`, so the new case reaches the runner with no recorder change; the runner adds one arm: run the settle task with `aw` and give TestHost the part. AW1's "TestHost settles from a script" is this, with the spec's stubs as the script |
| Cancel on a new key, a freed block, a `latest!` | Not observable natively (tasks end at their start). Specs that test it stay in `(only web blitz dvui)` (Q1 of section 14) |
| `init!` gets `Ctx(Model)` (3.7 row 5) | `Native.run!` calls `init` with the recorder, so a task or request of `init!` is seen |

### 16.7 Alternatives rejected

| Option | Why not |
|---|---|
| A pure `Ctx` for `roc test` | Not possible: a `Ctx` handler is `=>` (16.1, 1 to 3). Making `Act` pure means making every `Ctx` field pure, and the web fields are hosted calls |
| Handlers return their sends (an outbox, requests as data) | Every `Ctx` handler and method changes (a statement becomes a threaded value): the full refactor. The user rejected requests as data (`docs/BOINK_TASK_WRITES.md` 2, row L) |
| A recorder in Roc with no host (a captured `var`, `Stream` state) | 16.1, 4: no Roc value can carry state out of a `{}`-returning call |
| A fourth `Ctx` field for tests (`record!`) or a test mode flag in `Ctx` | Every platform builds the record and every `zoom` lifts it: release code changes ([source] `Ctx.roc:10-15`, a field per kind costs code in each zoom), and it still needs a cell |
| The cell in the web platform's check flavor, run under Node | That is SP2's runner without a browser: the engine and `runtime.js`, not the TestHost oracle, and a wasm build per app |
| The cell in the desktop or DVUI host | Released hosts: a hosted function there is in the host binary of a release (DVUI host bytes are recorded in `perf/sizes.tsv`). They already run specs on the real engine (SP3) |
| A copy of the app with its header rewritten (`sed`, as `scripts/blitz.sh:605`) | Copies files and rewrites relative paths; `--replace-dep` leaves the app alone and is the repo's flavor mechanism |
| Status quo: effects only on the engine runners | Keeps TestHost out of effects, so reply, timer and task semantics have no second implementation to compare with, and each effect spec needs a browser, Blitz or DVUI build. Kept as the fallback if the spec platform is not wanted (Q6) |

### 16.8 Zero cost in release

The prototype's core change (16.4, in `packages/core/TestHost.roc`) and the spec platform in the tree, built in release by `scripts/perf-record.sh sizes` in `.tmp/wt-sp1b-proto` against `perf/sizes.tsv` [measured, `.tmp/sp1b/sizes.log`]:

| Key | Bytes |
|---|---|
| web/size/counter.wasm | 69,011 |
| web/size/jsbench.wasm | 92,891 |
| web/size/todomvc.wasm | 115,100 |
| web/size/stress.wasm | 143,159 |
| web/size/shared.wasm | 95,449 |
| web/size/outer.wasm | 68,055 |
| web/size/widgets.wasm | 327,289 |
| web/size/jsbench.wasm | 80,050 |
| web/size/todomvc.wasm | 96,594 |
| web/speed/jsbench.wasm | 98,821 |
| runtime.js | 84,098 raw, 23,399 Brotli 11 |

"pass: every size equals the record": 0 B in every release output.

`Ctx`, `Io`, `Await` and `View` are unchanged, and the spec platform is only named by `--replace-dep` in test builds, so no release input changes.

### 16.9 Steps (for BOINK_CONSOLIDATE.md 6.2)

```
| SP1c | Core `TestHost.Sent`, `recorder`, `dispatch_with!`, `reply`; `platforms/spec/` (cell host, `Task`, `WebSocket`); `Native.run!` with the effect layer (docs/BOINK_SPECS.md 16); `zig build spec-native`, then in `test` | `packages/core/TestHost.roc`, `packages/spec/`, `platforms/spec/`, `build.zig` | `examples/fetch_l3/app.roc` spec (stub-http, run-effect, expect-pending-effects) and a ports spec (emit-port, expect-port-sent) pass natively; a mutant reply (drops the body) fails; sizes equal | SP1 |
| SP1d | Task nodes and `ctx.run!` tasks natively (16.5), timers on `advance` | `packages/spec/` | `examples/tasks_l3/app.roc` and `examples/debounce_l3/app.roc` specs pass natively; verdict lines equal SP2's on the same specs | SP1c, SP2 |
```

SP1c may land before SP2: its verdict lines then wait for SP2 to be compared. It must land before SP4, so migrated effect scripts can run natively too.

### 16.10 Open questions

| # | Question | Default |
|---|---|---|
| Q1 | Name of the step: one `zig build spec-native` for all apps, or one build per app in `test`? | One step, in `test`; the build per app is one `roc build` (0.8 s dev for the prototype) and one link. **Answered in SP1c (default): one step `spec-native` (`platforms/spec/run.sh`), in `test`** |
| Q2 | Digests natively: from a `DIGEST` stub, or compute SHA-256 with `Crypto.SHA256` (only SHA-256 is a builtin)? | A stub; SHA-256 computed when no stub is given. **Answered in SP1c (default): the body of a stub with the URL `DIGEST`; without one, SHA-256 of the bytes, and no bytes for another algorithm (a failed digest)** |
| Q3 | Does `sleep!` in a task advance the virtual clock? | No: it returns at once, as `Await.scripted`. **Answered in SP1c (default): no** |
| Q4 | Check the writer of each task write natively (16.6), once X2b lands? | Record it now; a check step after X2. **Answered in SP1c (default): `access!` records `mode >> 8` of each write (`Native.Held.writers`, kept in the runner state); no check step yet** |
| Q5 | A reply's env: the env at the send (TestHost today), or the block's env at reply time after a keyed move, as the web host? | The env at reply time: TestHost finds the block again by its item path (`Entry.path`) [inferred]. **Answered in SP1c (default): a send carries a `TestHost.Block` (item keys and env); `TestHost.reply` and `access!` take the env of the block now (`TestHost.env_of`), and a reply to a block whose item left is dropped, as the web host [checked, a TestHost expect]** |
| Q6 | Is a third platform (test-only, about 80 lines of host) worth it, or do effect specs stay on the engine runners? | Take the spec platform: it gives the oracle for effects and keeps every spec on four runners **User decision (2026-11-26): yes, add the test-only `platforms/spec`; SP1c and SP1d go ahead in their plan order** |

### 16.11 Built (SP1c, 2026-11-26)

What landed, and where it differs from 16.3 and 16.4.

| Part | Built |
|---|---|
| Core `TestHost` | `Sent(s)`, `recorder`, `reply` as 16.4, with a `Block` (item keys and env, `root`, `env_of`) in place of the env (Q5). `dispatch_with!` is not built: `dispatch_given` and `CtxCall` replace it (below). `dispatch` is `dispatch_given` with no models, so `NeedsCtx` stays |
| Why not `dispatch_with!` | The native steps (`click` with its focus moves and toggles, `press`, `advance`, ...) are one pure function, and a `Ctx` handler is `=>`: a pure function cannot call it (a type error, checked), and `Native.check` must stay pure for `roc test`. An effectful copy of the steps would duplicate about 500 lines. So the steps stay pure and `run!` replays: `dispatch_given(h, node, event, ev, given)` runs the Ctx handlers from `given` (the model each one gave, in order) and stops at the first one past it with `NeedsCtx(call)`; `Native.run!`'s `settle!` calls it with a recording `Ctx`, takes its sends from the cell, and runs the step again from its start. The step is pure, so the replay reaches the same handler with the same model. A step reaches a few Ctx handlers, so the replays cost little; bound 10,000 per step |
| Sends, in order | Taken right after each handler's write (`fire`): requests wait for `run-effect` (numbered in send order over the run); timers wait for `advance` (a key replaces its timer; 0 ms, `now!`, is answered at once with the virtual clock); the URL and digests are answered at once; tasks run after the step; a cancel drops the timer with its key; a command on the port `boink.nav` moves the location and its history and queues the host's answer; port sends go to the outbox; log lines are kept. Not modeled yet: dialogs and focus requests (`say!` 7, 8, 9); edit reports (10) need read sets |
| Steps | `run-effect N` (the stub for the request's URL; `stub-http-reject` names a stub's label or the URL; a second run of N fails, as does a request with no stub: `no stub for GET /a`), `expect-pending-effects N` (requests not yet run), `answer-port` (staged for a task's port call), `expect-port-sent NAME K TEXT` (the K-th send on NAME, compared as text), `emit-port` (now runs a Ctx port handler), `advance` (ticks and timers on one clock, ticks first at one time). `Step.for_runner` places them for `run!`; `Step.for_host` (for `check`) still refuses them |
| Tasks | A `Task` send runs after the step, to its end, with an `Await` over the staged answers (16.5) and the cell holding a `Native.Held` (host, deferred writes, port calls, writers); its deferred writes apply when it ends, last first, then its end write; what it sends is taken after it. Task nodes do not start yet (SP1d) |
| `platforms/spec/` | `main.roc` (the cell slots, `main_for_host!` runs the spec files named on the command line and prints the verdict lines, exit 1 on a failure), `Host.roc` (`cell_put!`, `cell_take!`, `print!`, `arg!`, `read!`), `Task.roc` and `WebSocket.roc` with the web API (children run at once, in order; no network: `connect!` gives `Network("no WebSocket in native specs")`), `host/main.zig` (about 150 lines), `run.sh` (the build, link and run per app) |
| Gate [checked] | `examples/fetch_l3/specs/fetch.scm` (29 steps: two requests answered out of order, a 404, headers, a rejection, a timeout) and `examples/ports_l3/specs/ports.scm` (11 steps: the `init!` port send, three `emit-port`s through the Ctx handler, the subscription leaves at level 3) pass natively, and so does `examples/counter_l3/specs/counter.scm`. A mutant whose reply drops the response body fails the fetch spec at step 9. `roc test` of `packages/core` (95) and `packages/spec` (97) pass |

## User decision: the missing roc-playwright calls (2026-11-26, relayed by session 06)

| Step | Calls |
|---|---|
| First roc-playwright PR (open: niclas-ahden/roc-playwright#3) | `select_option!`, `focus!`, `blur!`, `is_focused` / `is_not_focused`, `page.clock()`, web storage |
| Second PR, after the first lands | `Element.dispatch_event!`, `key_press!` by key text (open key names: F13, `"+"`, non-ASCII), a strict `Element.press!` |
| Not proposed upstream | `Element.evaluate!` (it takes JS strings); its stopgap stays local |

Until each lands in a release, the stopgaps in `tests/spec/Missing.roc` and the test-only `platforms/web/www/test-clock.js` stay; the web runner replaces each with the real call (`page.clock()` for the test clock) when it exists.

## 17. Reactivity checkpoints (RT1)

One declarative way to state what a step costs (user request 2026-11-29; plan rows RT1a to RT1i of `docs/BOINK_CONSOLIDATE.md`). The engine keeps the counters (RT1a: `hostlib/engine/engine.zig`, `Counts` and the hole buckets, comptime `DEBUG` and `H.counters` only); a spec marks a checkpoint; each runner prints the counts of the checkpoint's window. Their counts are in one record per spec, `DIR/NAME.react`, which `scripts/react.sh` checks and writes (17.5, RT1c).

### 17.1 The step

```scheme
(click (css "#add"))
(expect-react "add" :at-most calls writes :skip starts cancels ends running)
```

| Form | Meaning |
|---|---|
| `(expect-react "NAME")` | A checkpoint. NAME is not empty and unique in the spec (the parser refuses a second one, also in another `only` block). It checks the render law and the debug check, whose failure fails the step as `expect-law` does, then prints its `react` lines. A core step on native, web, desktop, dvui and dvui-walk; macOS refuses it |
| `:at-most KIND...` | These kinds pass at most their recorded value: a drop passes (the compare prints `better`), a rise fails. Deltas only (a gauge is refused: "running is a gauge"); `all` names every delta kind, the hole buckets included |
| `:skip KIND...` | These kinds have no line at this checkpoint (a count that depends on layout or real time). A kind is in one list at most, once; `law` and `check` are no kinds and are always there |

The canonical line keeps the kinds in the order of 17.2: `expect-react "add" :at-most calls writes :skip starts cancels ends running` (`Emit.step`; `Emit.read` reads it back). `until` does not repeat a checkpoint.

**Window.** All the work from the start of the last action step to the checkpoint: every update of that step (a click's refresh, the settles it caused, a task's write), on the DVUI walk every frame. An action step is every step but a check (an `expect-` step, `until`, a `(host expect ...)` line), a mark (`mark-node`, `mark`, `delta`), a report (`labels`, `screenshot`, `dump`) and a staged answer (`stub-http`, `stub-http-reject`, `answer-port`): `Step.is_action`, and `acts` in the desktop and DVUI drivers. Before the first action step the window is the start, the mount included. A runner reads its counters before each action step and at the checkpoint, and prints the difference (a gauge: its value at the checkpoint); only a spec with a checkpoint reads them, so no other spec does more than its steps. After a `reload` (web) the window starts again at 0.

### 17.2 Kinds

| Kind | Meaning | Delta or gauge |
|---|---|---|
| `calls` | Hole and keys calls, the debug check's and the render law's not counted | delta |
| `keys` | Keys the keys holes gave (a drop self's range: 1) | delta |
| `ix` | Index passes (IX1: the index holes of an item that moved) | delta |
| `awaits` | Tasks started by awaits | delta |
| `settles` | Await parts swapped in | delta |
| `updates` | Refreshes and settles (a host's mount is not one) | delta |
| `writes` | Tree or DOM ops applied (each host its own ops: the numbers differ between hosts) | delta |
| `starts`, `cancels`, `ends` | The task layer's tasks started, canceled, ended | delta |
| `running` | Tasks running at the checkpoint | gauge |
| `blocks` | Live blocks at the checkpoint | gauge |
| `holes` | One line per hole bucket with calls: `hole KIND READS N`, the hole's kind (`text`, `attr`, `prop`, `bool`, `style`, `keys`, `show`, `switch`, `await-key`, `select`) and its read set as `boink explain` prints it (`text rows#`, `keys rows`; `all` for a hole that reads all or a build without sets) | delta |

### 17.3 The lines

```
ok 4 expect-react "plus" :skip starts cancels ends running
react "plus" calls 6
react "plus" keys 2
react "plus" ix 0
react "plus" awaits 0
react "plus" settles 0
react "plus" updates 1
react "plus" writes 1
react "plus" blocks 5
react "plus" law ok
react "plus" check ok
react "plus" hole await-key all 1
react "plus" hole keys all 1
react "plus" hole show all 1
react "plus" hole text all 3
```

One line per kind not skipped, in the order of 17.2; `react "NAME" refused KIND # REASON` in place of a kind the runner cannot count (never a silent zero); `law` and `check` (`ok` or `broken`; `refused check # REASON` where the runner has no debug check); the hole buckets; `mode at-most KIND...` last with `:at-most`. The lines follow the verdict line, also after a `fail` (with `law broken` or `check broken`). A count mismatch is no verdict failure and does not end the run: the compare (17.5) judges every count of the run.

### 17.4 Runner support

| Kind | native | web | desktop | dvui, dvui-walk |
|---|---|---|---|---|
| `calls` | `TestHost.total_evals` (no read sets: every reachable scope refreshes) | `stat_all(8)` | `engine::counts` | `E.Core.counts` |
| `keys`, `ix`, `awaits`, `settles`, `updates` | refused (no engine counters) | `stat_all(9..13)` | `engine::counts` | `E.Core.counts` |
| `writes` | `TestHost.total_writes` | `stat_all(15)`: the op list's length at each apply, added (check host; on a hydrating start the ops `hydrateFrom` adopted count too) | `view::v().applied` | `script.OPS_DONE` plus the current `tree.ops` |
| `starts`, `cancels`, `ends`, `running` | refused (no task counters) | refused (runtime.js keeps none) | `tasks::counts`, `tasks::running` | `tasks.counters()` |
| `blocks` | refused (no blocks) | `stat_all(14)` | `engine::counts` | `E.Core.counts` |
| hole buckets | refused (no read sets) | `stat_all(17)` marks them at the window start, `stat_all(16)` gives the calls since the mark | `engine::hole_counts` | `E.Core.snapshot`, `holeCounts` |
| `law` | `TestHost.lawful` | `app.law` | `view::law()` | `Run.law` |
| `check` | refused (no debug check) | `app.promises` | the debug check's report (`--boink-check`) | the engine's report and the tree checks |

On web the window start and the checkpoint read the counters without touching the app's heap: the 8 numbers are plain reads, the mark (`stat_all(17)`) copies each bucket's count into a static table of the check host, and the bucket text (`stat_all(16)`) is built in static buffers (`E.holeCountsIn` with fixed-buffer allocators: the text gets its whole 64 KiB buffer before the first line, so it holds exactly 65,532 bytes and a longer one traps, never cut short; the work has 192 KiB of its own), so `heap_live`, `stat_allocs` and `dealloc_miss` are those of the same spec without a checkpoint (before RT1b's review the text was a heap buffer kept between reads). Each action step of a spec with a checkpoint costs web one more `evaluate` round trip (the mark), so work that runs in real time (fetch stubs, port answers) may settle at other points than in the same spec without one: a spec with `expect-react` stays driven by `advance`, not by real time.

The macOS runner refuses the step (6.13). Release builds pay 0 B: the counters are the engine's check-only code (RT1a), the web export is the check host's `stat_all`, the desktop driver is the cargo feature `spec`, the DVUI driver and `script.OPS_DONE` are in the spec hosts only; `scripts/perf-record.sh sizes` is unchanged.

### 17.5 The record and `scripts/react.sh`

The counts of a spec's checkpoints are in its record, `DIR/NAME.react` beside `DIR/NAME.scm` and its `.verdict`: a TSV with a header, one row per checkpoint and kind and one column per runner (`native`, `web`, `desktop`, `dvui`, `dvui-walk`). The numbers are each runner's own: the engine runners agree on most kinds, `writes` differ by host, and native counts the TestHost model, which has no read sets. A cell is `-` where the runner does not run the spec or has no count of the kind (refused, skipped); a hole bucket that a runner reached the checkpoint without calling is `0`. Rows follow the spec's checkpoints, and the kinds the order of 17.2, the buckets last. The `:at-most` marks are not in the record: they are the spec's, and the runners print them (`mode at-most`).

```
# react record of tests/spec/specs/react_ix.scm: the counts of its expect-react checkpoints on each runner (docs/BOINK_SPECS.md 17.5)
# written by scripts/react.sh update; edit only through it. "-": the runner does not run the spec, or has no count of the kind
# kinds: delta calls keys ix awaits settles updates writes starts cancels ends hole; gauge running blocks; ok or broken law check
# columns: checkpoint kind native web blitz dvui dvui-walk
prepend	calls	-	6	6	-	-
prepend	ix	-	3	3	-	-
prepend	hole text rows#	-	4	4	-	-
```

| Command | What it does |
|---|---|
| `scripts/react.sh check [--runner R]... [--out DIR] [--output FILE] [--record FILE] [SPEC...]` | Compares the `react` lines of the last spec gate runs (`build/spec-native`, `.tmp/spec-web`, `.tmp/spec-blitz*`, `.tmp/spec-dvui`, `.tmp/spec-dvui-walk`), of DIR (a gate's work directory, one runner), or of FILE (one output, one spec) with the records. One line per changed cell, then a summary line (`react: 1 worse; 155 same (3 specs, 5 runners)`); an unchanged tree prints only the summary. Fails (exit 1) on any change but a drop of a count its checkpoint marks `:at-most`: an exact count that rose (`worse`) or dropped (`better ... exact`), a changed gauge (`changed`), `law` or `check` `broken`, a cell with no record (`new`) or a recorded cell the run does not print (`gone`), and the runs of one runner that disagree (`split`: an `--opt` level or a walk variant) |
| `scripts/react.sh update [--allow-worse] [--runner R]... [--out DIR] [--output FILE] [SPEC...]` | Writes the records from the same outputs (with `--runner`, only that column) and prints the change lines, so the commit message gets the table. A `worse` cell is refused without `--allow-worse`; `broken` and `split` are always refused (a broken law is a failing spec, never a record), and then nothing is written. A row with no count goes, and so does a record with no row |
| `scripts/react.sh run --label L [--runner R]... [SPEC...]` | Runs the spec gates, each runner its own capped job (`scripts/job.sh medium`, one at a time; SPEC... leaves out their mutants), and keeps the outputs in `.tmp/react/L/` |
| `scripts/react.sh diff A B [--tsv] [--runner R]... [SPEC...]` | The change lines from label A to label B (`rec`: the records); a report, exit 0. `--tsv`: tab-separated fields |
| `scripts/react.sh compare REV_A REV_B [--keep] [--runner R]... [SPEC...]` | A worktree of each revision (`.tmp/react/wt-SHA`, removed after unless `--keep`), `run` in each, then `diff` |
| `scripts/react.sh show SPEC [--where]` | The spec with each checkpoint's recorded counts after it (`split`: the engine runners differ on a kind other than `writes`; native is the model); `--where` adds the `boink explain` positions that each hole bucket may count (same read set, a kind that fits; the binary is `BOINK` or `zig-out/bin/boink`) |

Each spec gate ends with `scripts/react.sh check --runner R --out WORK SPEC...` over the specs it ran: spec-native (`platforms/spec/run.sh`, in `test-native`), spec-web and spec-web-apps (`scripts/spec-web.sh`; not `--serve-dir`, whose apps are another build's), spec-blitz and its parts, spec-dvui, spec-dvui-walk (`scripts/spec-driver.sh`). No new suite run: a pass over text outputs, about a second. A mutant whose verdict lines equal the golden is killed when `check --output` fails on its output. `BLESS=1` writes verdict goldens only; counts go into a record only through `update`, two separate acts, so a bless never accepts a count.

**Rule.** Whoever changes a count runs `scripts/react.sh update` and commits the record in the same commit, as for a `.verdict`; a count that another session moved fails this session's gates until that session updates the record.

**Cheap path.** The record is the count of HEAD. An agent that changes the engine runs the usual spec gates; their `check` lines are exactly the counts the change moved. `diff` and `compare` are for two builds that are not landed (two prototypes).

### 17.6 Built (RT1b)

| Part | What it does |
|---|---|
| Specs | `tests/spec/specs/react.scm` (every runner but macOS, on `tests/spec/react.roc` and `tests/dvui/apps/spec_react.roc`): the mount; "+" with a check between the action and the checkpoint; "add" (`:at-most calls writes`); an `advance` after another "+" (the advance is the last action: 0). `react_tasks.scm` (web, desktop, dvui, dvui-walk, with `(seed 1)`; the walk's counts equal DVUI's): an await's start and settle, a task node canceled by a hide (`starts`, `cancels`, `ends`, `running`). `react_ix.scm` (web, desktop; the template `tests/spec/react_tpl`): three index passes on a prepend, buckets `text rows#`, `text rows.label`, `keys rows` |
| Tests | `Step.roc` (the grammar, its errors, unique names, `is_action`), `Emit.roc` (the canonical line and its round trip; `every.scm` has two checkpoints), `React.roc` (window and lines), `Native.roc` (the native lines of a checkpoint) |
| Gate mutants | spec-web: every count one more (`React.window`), the window that starts at every step. spec-blitz, spec-dvui, spec-dvui-walk: the react app with one more hole call per refresh. Each killed by react.scm's record alone (its verdict lines do not change; `scripts/react.sh check`, RT1c) |

### 17.7 Built (RT1c)

| Part | What it does |
|---|---|
| Tool | `scripts/react.sh` (the commands of 17.5; the program is `scripts/react.py`). The kinds and gauges come from `Step.react_kinds` |
| Records | `tests/spec/specs/react.react`, `react_tasks.react`, `react_ix.react`, seeded from RT1b's per-runner counts goldens (`NAME.HOST.counts`, equal cell by cell; they and their compare in `scripts/spec-verdict.sh` are gone) |
| Gates | The `check` of 17.5 at the end of spec-native, spec-web, spec-web-apps, spec-blitz (and its parts), spec-dvui and spec-dvui-walk; the drivers' and spec-web's mutants killed by `check --output` when their verdict lines are equal |
| Gate mutants | spec-native: react.scm's record with one native cell changed, checked against its native output: an exact count that rose fails, one that dropped fails, an `:at-most` count that rose fails and one that dropped passes, and a row of a checkpoint the spec lacks fails |

## 18. Form-field lines on the web runner (JF1)

The parity specs of form fields (`tests/parity/specs/edits_*.scm`, `select_each.scm`, `radio_checked.scm`) run on the web and Blitz runners with one golden. Four host lines, which the Blitz harness has, run on the web too, in `(only web blitz ...)`; `Step.web_host` lists them, and native and DVUI refuse them as any host line.

| Line | Web meaning |
|---|---|
| `(host type "CSS" "TEXT")` | Click the element unless it has the focus (a script focus would put the caret at the start, as the harness's click does not), then Playwright's `keyboard.type` of TEXT: a key per character, each with its `beforeinput` and `input` |
| `(host clipboard "TEXT")` | `navigator.clipboard.writeText(TEXT)`, what Ctrl+V then pastes. The runner's context has the `clipboard-read` and `clipboard-write` permissions; a page with no clipboard (not a secure context) fails the step |
| `(host expect selection "CSS" A Z)` | The field's `selectionStart` and `selectionEnd` in characters (code points of the value before them, as the harness counts them); a field with no selection (a checkbox) fails with "is not a text field" |
| `(ime enable)`, `(ime disable)`, `(ime preedit "TEXT" [CURSOR])`, `(ime commit "TEXT")`, `(ime clear-commit "TEXT")` | A composition in the focused field through Chromium's DevTools protocol (`tests/spec/cdp.mjs`, a 5 s limit, run by the runner with a 10 s limit): `preedit` is `Input.imeSetComposition` (CURSOR in bytes of TEXT, as the harness, made UTF-16; default the end), `commit` is `Input.insertText`, `clear-commit` sends an empty composition and then `Input.insertText` in one burst (I5). A browser has no input method to switch: `enable` and `disable` do nothing. The runner starts Chromium with `--remote-debugging-port=$SPEC_CDP_PORT`, which `scripts/spec-web.sh` (and every runner that runs these specs) sets to a free port; without it the step fails with "ime needs Chromium's DevTools port in SPEC_CDP_PORT" |

The keys F1 to F12 are keys of `press` on the web too. A spec whose lines differ on the two runners only by a host's `wait` (the web's test clock moves by `advance`) gives each its own line in `(only web ...)` and `(only blitz ...)` and has a `NAME.web.verdict` for the web lines (`edits_w3`, `edits_w4`). `edits_undo_web.scm` and `examples/hydrate_fields_l3/specs/hydrate_fields.scm` (a served page, `(page "/hydrate_fields/")`; spec-web-build builds and prerenders its app) are web only. The runner lines of a held boot (JF3) are host lines of the web runner too: 6.18.

Mutants (`scripts/spec-web.sh`): runner mutants of `type` without its click, `clipboard` writing another text, `expect selection` in UTF-16 units, and `ime commit` sent as a preedit; served mutants of each write-back rule of `runtime.js` (docs/BOINK_CONSOLIDATE.md, row JF1, has the list with each kill line).

Limits of these specs:

- The commit dedupe for Firefox (an `input` with the committed text after `compositionend`, with `isComposing` false) has no spec and no killing mutant: the tools have no Firefox.
- The later-task rule of I5 (a cleared preedit counts as a cancel only when no commit comes before the next task) has no killing mutant: through the DevTools protocol, Chromium delivers a cleared preedit and a commit sent in one burst as one composition, so a cancel decided at once gives the same lines. How an input method on Linux (IBus, Fcitx) delivers them is not tested.

### 6.23 Built (RT11, RT7, FM4): the leave steps, the shell of the routed example, and served mutants of generated and core files

A spec tests `<boink:leave>` ([docs/GUIDE.md](GUIDE.md) "Routing") with two steps and one Blitz host line.

| Step | Meaning |
|---|---|
| `close-window` | The user closes the window. The web runner sends a cancelable `beforeunload` event (a mounted guard cancels it, as the browser would ask); Blitz and the native runner ask when a guard is mounted. The outcome is read by `expect-held` |
| `expect-held "close"` / `"none"` | `close`: a leave guard with `when` true held the close, and the answer of the dialog was Cancel. `none`: the window would close |
| `(host dialog discard)` | Blitz only: the answer of the next close dialog is Discard (the default of the harness is Cancel). With no spec line the harness never shows a dialog |

`tests/spec/specs/leave.scm` (with `tests/spec/leave_tpl`) runs on the native runner, the web and Blitz: a guard holds a navigation by its `holds` level (`Path`, `Query`, `Fragment`), `Router.proceed!` and `Router.stay!` answer it, a query-only move passes a `Path` guard, and a mounted guard in a component counts. `tests/blitz/leave/leave.scm` has the Blitz window: the close of the main window asks once for each window with a guard, Cancel keeps the app, Discard for every window ends it, and a click on a fragment link under a `Fragment` guard is held. `tests/dvui/scripts/leave.scm` and `leave_close.scm` run on both DVUI drivers (the walk clicks the buttons of the question box; `(host dialog discard|cancel)` and `(host expect asked N)` as on Blitz), with the host mutants `dvui-leave-back-ignored` and `dvui-leave-navigate-ignored`. On macOS (MS-L1) `close-window` and `expect-held` run too: `examples/macos/nav/specs/leave.scm` has the guard on the implicit window, with the macOS steps `quit`, `answer-question` and `expect-quit` (6.13).

`initial-location` runs on the web, native, Blitz, macOS and DVUI runners (the Blitz host takes the location as `--route=URL`, the DVUI drivers as the first line of the flags). On DVUI, `back` and `forward` are the window's gestures (the walk presses Alt+Left and Alt+Right) and `navigate` is a push of the host's own. On Blitz, `expect-focused` works after a focus that a task asked for (the focus effect of a form, `ctx.focus!` in a task): the host applies it after the task ran.

Served mutants. `served_mutant NAME SPEC CHECK FILE OLD NEW` in `scripts/spec-web.sh` builds a copy of the tree with one line of `FILE` changed and expects the spec to fail at a `CHECK` step. Besides the runtime files and the spec's app, `FILE` can now be:

| FILE | How it is mutated | Example |
|---|---|---|
| A file of `packages/core` | The app is built with the changed package | `Form.begin` lets a second submit through: `expect-request` fails (`examples/form/specs/form.scm`, six mutants) |
| `platforms/web/www/router.js` | The page is served with the changed add-on | The router takes no link click: the root layout's counter starts again at `expect-text` (`examples/routes/specs/routes.scm`) |
| A module that boink generates (`examples/<app>/.boink/<app>/Route.roc`, `Routes.roc`) | boink stages the app in the copy, the module is changed in the stage, and roc builds the stage alone (it has no `routes/`) | `Route.href` does not encode a segment: `expect-current-location` fails |
| A file of a Roc plugin app (`Build.roc`) | The file is copied into the tree of the copy, with the plugin platform | A routed app's base path |

### 6.24 Built (STBLK): a page whose browser blocks site data

| Part | What it does |
|---|---|
| The hook | `platforms/web/www/test-blocked-storage.js`, which serve.mjs puts in a page, before its scripts, only when the page URL has `blocked-storage` (both areas), `blocked-storage=local` or `blocked-storage=session` (that area). A read of the blocked property throws `SecurityError` |
| `(host page-script other-tab)` | Writes a key in each area that is not blocked and sends the `storage` event of another tab |
| Specs | `tests/spec/specs/blocked_storage.scm` (each operation gives `Failed`), `blocked_storage_session.scm` and `blocked_storage_local.scm` (the other area still gets events), `blocked_storage_full.scm` (a full store gives `Quota`); app `tests/spec/blocked_storage.roc` |
| Release | 0 B: `scripts/hold-check.sh` checks that the release flavor's files do not name `testBlockedStorage` |

### 6.25 Built: the frame counters of check hosts

The web check host and the DVUI spec hosts count each turn of a frame loop (`main.game`; `hostlib/framestats.zig`). A release host has no counter. With the steps that move the clock (`advance`), a spec is the headless check of a game: run some frames to warm up, reset, run more frames, and assert. The runner exits with 1 when a count is wrong. The replay of the command list is the real one of the host: on a host with no GPU a list is refused and counts as dropped.

| Line | What it does |
| --- | --- |
| `(host frame-stats reset)` | zeroes the counts; the list of the last turn is kept, so a move after the reset counts |
| `(host expect frame-stats NAME N)` | the counter is N |
| `(host expect frame-stats NAME max N)` | the counter is at most N |

| Name | Count since the last reset |
| --- | --- |
| `turns`, `vsync`, `arrival` | calls of the loop: all, at a display refresh, at an arrival |
| `lists` | command lists with more than the contract word |
| `refreshes` | turns followed by a refresh of the view for `Out.changed` (or by the report of a stale hole) |
| `reads` | answers of `read_buffer` given to a turn |
| `dropped` | `CommandInvalid` and `Unsupported` reports given to a turn |
| `allocs`, `bytes` | the most Roc allocations and requested bytes of one turn. They include the model box and the list of reports |
| `services` | the services that are open now, also before a reset (web only) |
| `largest` | the largest single Roc request (`roc_alloc` or `roc_realloc`) of one turn. A copy of a store is one large request, also when the turn makes no more allocations than before. Web: `stat_all(29)` |
| `moved` | turns whose command list has another data pointer or capacity than the list before |
| `shared` | turns whose command list is not held exactly twice at return (the model and `out`); a list that the compiler made at build time counts |

The next turn gets the counts of the last one as the report `FrameStats({ allocs, bytes, commands_moved })`. The web check host also runs the capture check (`expect-law`) after each turn. In a turn the check walks the model only when a reply started or a part of the model has more holders than at the last walk. Each refresh of the view walks it, and so does every 60th turn with nothing to show. The bytes and counts differ between `--opt=speed` and `--opt=dev`, so a limit is better as `max N`.

The Blitz spec host counts the same turns (platforms/blitz/host/src/framestats.rs) since perf-010 T6. It has no `state-lists`.

#### The state lists, the boundary copies and the service steps (perf-010 T4, T5, T7)

| Line | Hosts | What it does |
| --- | --- | --- |
| `(host expect state-lists NAME [max] N)` | web, DVUI | the state lists of the model since the last `frame-stats reset` |
| `(host expect copies NAME [max] N)` | web, DVUI, Blitz | the bytes at the frame boundary since the last `frame-stats reset` (since the start if none) |
| `(host service-stats reset)` | web, DVUI | zeroes the service step counts |
| `(host expect service-stats NAME [max] N)` | web, DVUI | a service step count since the last `service-stats reset` |
| `(host expect job-heaps N)` | macOS | the heaps of `core.Worker` jobs and services that live now, also those an answer keeps (hostlib/jobs/heap.zig) |
| `(host expect job-heap-bytes N)` | macOS | the bytes of memory those heaps hold |

| `state-lists` name | Value |
| --- | --- |
| `watched` | the heap blocks of the model after the first counted turn: the model box and each list or box that a word of the model points to, less the command list |
| `turns` | the turns that compared them |
| `moved` | turns where a watched block has another pointer or capacity than at the turn before |
| `shared` | turns where a watched block has more than one holder |

| `copies` name | Value |
| --- | --- |
| `list_bytes` | the bytes of the command lists that the game gave (lists with more than the contract word) |
| `list_copied` | the bytes of those lists that the host copied: web game.js (the bind group cache records, the posts, a list kept until the device is there), DVUI (the posts, the list given to the GPU library by its C table: the window host holds the list by reference), Blitz (the posts, a mutant copy) |
| `raw_bytes` | the bytes of the turn input: events, readbacks, mail |
| `raw_copied` | the bytes of that input that the host copied: web (written into wasm memory, readbacks copied out of the mapped buffer), DVUI and Blitz (answers and mail copied into the input) |

| `service-stats` name | Value |
| --- | --- |
| `steps` | the service steps since the reset |
| `allocs`, `bytes` | the most Roc allocations and requested bytes of one step, counted around the Roc call (web: in the service's worker, jobs.js `jobStats`; DVUI: on the service's thread, hostlib/jobs `service_stats`) |
| `services` | the services that are open now, also before a reset (web only) |

A steady service step makes no allocation at --opt=speed and size: the host holds the step function boxed (core `Worker.Next`), and the next function takes its block. A dev build makes one block per step, so the DVUI drivers run `service_steady` at speed only. The web check host has the test export `stat_list` for the state lists (a `debug_exports` name: the release flavor has none).

### 6.26 Built (JE-S1): JS effects

| Step | Meaning |
| --- | --- |
| `(answer-js "Pdf.text" ok "JSON")` | The next call of `Pdf.text` answers this JSON. The answers of one name queue in order |
| `(answer-js "Pdf.text" fail "JSON")` | It fails with this JSON of the error type |
| `(answer-js "Pdf.text" throw "message")` | It throws |
| `(answer-js "Pdf.text" hold)` | It waits until it is canceled |
| `(answer-js "Notes.open" handle)` | It answers a new handle, `{"boink_handle":N}` with N from 1 |
| `(emit-js "Maps.moves" "JSON")`, `end`, `fail "JSON"` | A value, the end or a failure on each running stream of the name. It fails when none runs |
| `(expect-js-call "Pdf.text" K "JSON")` | The K-th call (or stream start) of the name had this input. The order of keys and the space do not count |
| `(expect-js-listening "Maps.moves" N)` | N streams of the name run now |
| `(emit-component "Map" "ready" "JSON")` | What `send({ ready: ... })` of each `<Map>` does, for a runner with no browser |

A name is `Module.export`; a package's is `key/Module.export`. A stream start with a staged `ok` or `handle` starts without the real JS, and `emit-js` drives it.

The `answer-js` steps before every other step are staged before the app starts, so the calls of `init!` can take them.

| | Native runner (`Native.run!`) | Web runner |
| --- | --- | --- |
| A call with no staged answer | Fails the spec: "Pdf.text was called and the spec has no answer-js for it" | The real JS runs |
| `hold` | The task never goes on. The native runner does not cancel a task that `latest!` replaces, so that call stays held | A cancel ends it |
| The hook | Kinds 230 to 234 answer from the staged answers | `platforms/web/www/test-js.js`, in a page whose URL has `js`; `effects.js` asks it in dev and check builds only, so a release build (`--flavor=release`) runs the real JS |
| `emit-component` | Yes | Refused: the component's JS runs |

The other runners refuse these steps ("no JS on blitz"). `Step.check` refuses the effect steps as it refuses the port steps.

