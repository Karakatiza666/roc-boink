# Changelog

## Unreleased

- boink: `AwaitInfo.scope_deps` is removed; an item await's default key takes its scope from its read set, which is the same value after AW13 (row SD1; no generated output changes).
- AW14b step 1 and LC1b (reduced): under a write base the engine bounds a switch or await child and joins relative read names to the base (docs/BOINK_TASK_WRITES.md "AW14b result"; BOINK_CONSOLIDATE LC1b, done as reduced, and AW14b, step 1; design `.tmp/design/aw14b-lc1b.md`; docs/BOINK_WRITES.md). `hostlib/engine/compile.zig`: a switch or await slot under a write base (`BASE_MARK`) is bounded (LC1b), so a component's branch and part holes that name nothing read the use's scope, not the whole model; a derive child keeps its value. Rule R: under a base a relative name joins to the base, not to the label scope, for reads as for writes (`underScope`, the plain label-scope join); D2's swap in `labelsSet` is gone. Two behaviour changes under a base, neither reached by boink's output: a bare `""` (or `=` alone) is the label scope (D2's swap gave the base), and a relative edit token `=path` joins to the base, as a write token does. Calls: cards 20 to 14, comps 18 to 10 (`examples/dvui_tpl/cards/cards.txt`, `tests/boink/target_dvui_await_comp/comps.txt`), comps_tpl DropTag 12 to 7 calls and 2 to 1 keys. New engine tests "write base (LC1b)" (engine_context_test) and "rule R" (compile_html_test). No generated code or golden changes. Sizes: every web row -2 B (speed/jsbench_tpl -12 B); runtime.js 0 B. The rest of LC1b is closed: keeping `view_scope` outside components changes no read and needs a new engine mark; the pair half never reaches a component.
- AW14 (design D2): a component's handlers write the paths of its own state under its use's write base (docs/BOINK_TASK_WRITES.md "AW14 result"; BOINK_CONSOLIDATE AW14, done; docs/BOINK_WRITES.md). The engine reads a write base, op KEYED `n` 0 with byte 2 then its paths (`compile.zig` `BASE_MARK`): a handler's relative write labels join to it, holes keep the label scope, a relative base joins to the base around it, and the base crosses into switch branches, settled await parts and derive children with the label context (`scope 0 base`, LC1). boink wraps each use in its base (`Keyed("\u(2)/rows[].c", Tally.view(...))`, op 7 `n` 0 in the op list) and writes a component's handlers with relative labels (`click n k`), in parts too. Calls: cards `seen` 12 to 6 and `fix` 12 to 4, comps bump 10 to 4, comps_tpl drop 24 to 12 (keys 4 to 2). New golden and DVUI script `tests/boink/target_dvui_comp` (a handler in a component's `{#if}` branch), and a branch step in `tests/e2e/parts_test.roc` (`examples/parts_tpl/Counter.boink` has an `{#if}`). Only component goldens change. Sizes: every web row +385 B (speed +414 B); parts_tpl +473 B from D2 and +2,823 B from its new branch. Two budgets raised by user decision (2026-11-29; measured + 1 %, rounded up to 64 B): shared 101,056 → 102,208 B (measured 101,176) and todomvc_tpl 103,168 → 104,512 B (measured 103,420); perf/sizes.tsv updated. New rows AW14b, AW14c.
- SC1a: on DVUI a text hole has its own label scope when the holes of its element read different sets (docs/BOINK_TASK_WRITES.md "SC1a result"; BOINK_CONSOLIDATE SC1, done as SC1a; row SC1b added). `zig/boink/src/gen.zig`: new `ownTexts` (the AW5 rule of a part view, used in the view lowering only where the sets differ) in `viewScope`, `emitKid`, `emitBare` and `flatBare`; `<button>{row.name}: {row.n}</button>` gives `boink_scope("/rows.name", ...)` and `boink_scope("/rows.n", ...)` in place of one button scope, so a write of `rows[].n` no longer calls `{row.name}` (`window.txt` item click 3 to 2 calls). An element whose holes all read one set is unchanged. Golden `target_dvui_window` (`Rows.roc`, `Rows.explain.txt`); every web and macOS output byte-identical. Unit test "own text scopes (SC1)"; the IX1 unit test's inner label has two own scopes. 5 mutants killed. Docs: docs/dvui/TEMPLATES.md, BOINK_SCHEMA 20.2. Sizes equal the record. The attribute holes of one element still share one set (row SC1b, desktop session).
- SP4e: the sched suites of both hosts run as specs (docs/BOINK_SPECS.md 6.10, BOINK_CONSOLIDATE SP4e, done). One spec per app, `tests/dvui/sched/NAME.scm` with `(hosts desktop dvui)` and both apps (15), one `NAME.verdict` and one task-trace golden `NAME.trace` (the old `.expected` files' `  @` lines) for both drivers, and `tests/desktop/sched/search-real.scm`; the 31 `.txt`, 31 `.expected` and two `run.sh` of tests/dvui/sched and tests/desktop/sched are gone. New spec step `dispatch` (a host step of the desktop and DVUI drivers: the element's own handler for an event runs with the step's data, no input simulated; the old `fire` and `type`), and a bare `(host sim)` (the simulation after the world's `route`/`ws`/`process` lines; the desktop task layer records until it). Both spec drivers print the task trace to standard error; the desktop also its hole calls, and allows the leaks of abandoned tasks. `scripts/spec-from-txt.py` has a `sched` mode. `scripts/spec-driver.sh`: a spec with a `NAME.trace` runs at `BOINK_SIM_SEED` 0 (verdict and trace goldens) and 1 to 20 (verdict golden), the desktop's old hole-call limits (ticker 233, rules 160), a trace mutant and a seed mutant on both drivers. `dvui-test-sched` keeps sched.zig, the `--boink-test` runner and the cookbook test; `scripts/desktop.sh` drops `sched` and `bless-sched` (desktop-test-1: `unit fiberpf scripted net real`). Same pass set; the desktop traces equal the DVUI ones line for line on the Blitz harness. Lost on purpose: the per-step hole-call and op counts (RT1 brings hole calls back). Sizes equal.

- ED1b: a handler that edits two lists keeps O(1) edit reports for one of them (docs/BOINK_TASK_WRITES.md "ED1b result"; BOINK_CONSOLIDATE ED1b, done; row ED1c added, deferred). An edit report does not name its list, so before ED1b both lists of such a handler reconciled in full. `zig/boink/src/gen.zig` `editLists` now keeps one list, the first in source order: it keeps its `=` label and its reports; the edits of another list are plain writes, and that list reconciles in full by its keys. The engine and compile.zig do not change. `examples/dvui_tpl/swap` button `both`: 13 to 9 hole calls. New gen.zig unit test "one edit list per handler (ED1b)"; the mutant with no cap fails it and `swap.txt`. Every golden and every other example is byte-identical; sizes equal the record.
- TC2: an `{#await}` task may hold the parts of the model it binds at its start; the check host checks its start instead (docs/BOINK_TASK_WRITES.md "TC2 result"; BOINK_CONSOLIDATE TC2, done). A task binds the names it reads (D3), so a name that is a heap string (a name from the query) is held by the waiting task by design, and the deep capture check told it as a model capture. `platforms/web/host/host.zig` (check host only, 0 B in release): the replies of an await (made in its start, or by one of its tasks) are left out of the deep walk and the top check; the start must give the model box back with the refcount it had, and one more reference is told at the start as `model capture: a reply (task) of the "init" handler holds the model box (refcount 2, 1 before the start of its await)`. Handler replies are checked as before. The copy at the start (an allocation per bound value at every start) was rejected. `examples/ssr`: the `{#if path == "/greet"}` limit is gone, every page has the greet await; `ssr_await_write_check` uses `/greet?name=AwaitWriteLong`. `examples/search_tpl`: a long query (refcounted) and a write while its task waits (`LawWriteBound`). Docs: BOINK_SIGNALS 4.7 and 6.7 (rule, line, known gap: a plain-view task that captures the model record, not the box, is not told).

- BG2 and KM1: no unused `scope` or `props` in a component, and a test of the keys mask (docs/BOINK_TASK_WRITES.md "BG2 and KM1 result"; BOINK_CONSOLIDATE BG2 and KM1, done; row SD1 added). BG2 (found by the AW14 D2 probe, desktop session): a component that passes a prop on to an inner component got `boink_prop_N_x = |scope, props|` with `scope` unused, and `roc build` exited 2 on the warning. `zig/boink/src/gen.zig` `lowerComponent` names `_scope` or `_props` by a text scan of the prop's value (a constant reads neither), and `boink_op` of a component with no hole, keys, branch, await or handler arm takes `_scope, _props`. New golden `tests/boink/comp_pass_prop` (parent, middle, inner; roc check, roc test); on the base `gen.zig` it fails (`Middle.roc differs`, 6 warnings). KM1 (AW13 F2): unit test "keys mask (KM1)" pins the keys mask of an inner each over a root field (`rows tags`) and the stored marks; mutant M5 (the keys drop `enclosingBits`) fails it. M5 alone cannot change a stored mark: `isStoredEach` takes depth 0 only. No other golden changes; sizes equal the record.
- ED1: several edit reports in one handler (BOINK_CONSOLIDATE ED1, done; docs/BOINK_WRITES.md 3.4). A new item's keys (a range call at its report's place) and holes read the model after the handler, which has only the final list, so `rows = rows.append(a)` then `rows = rows.prepend(b)` mounted the appended row with the key and fields of the row before it (DVUI check: "a key of an each changed from "5" to "7""; web: a second `row-6`). `hostlib/engine/engine.zig` `applyEdits`: a report that mounts must be the last that inserts, removes or moves (an `update` may follow); else, checked before any report applies, the each reconciles in full. Remove then insert and swap then append still apply with no full keys call; one report stays O(1). `hostlib/engine/compile.zig`: a handler with edit reports on two or more lists (`=/rows =/cols`) gets `Handler.edits` 0, so those lists reconcile in full: a report names no list, and each stored each applied the reports of both. `refreshBlock` drops the `IX_PASS` bypass of its mounted-this-refresh skip (no later report moves a mounted block now). Composing the reports into final places (new items held as places, mounted after the last report) was built and passed the engine and dvui-tpl gates, but cost +322 B on every web row (counter, outer_tpl, jsbench_tpl over budget); this check costs +61 B. `twostep` (an append, then a report that does not fit) no longer makes the append's range keys call: `tests/e2e/edits_test.roc` 41 to 40 keys, `scripts/desktop.sh` edits expects as many calls as without reports (423). Tests: new `hostlib/engine/engine_edits_test.zig` (append then prepend, remove then insert, swap then append, insert then move then swap, two prepends then a remove and an update, a prepend then an update, an append then a report past the end, reports plus a plain write of another field, two lists; keys calls by kind, content, the debug check after each step); the IX1 unit test's append then prepend checks content and the law (no fake range keys); `examples/dvui_tpl/swap` has `twice`, `drop-insert`, `swap-append` and `both` (dvui-tpl); `examples/index_tpl` has `twice` and `index_tpl_test` the step `Twice` (e2e-templates part 2). Mutants killed: no check (unit test; swap.txt `twice`, render law with "r4" twice; index_tpl_test `Twice`, "row-6" twice), no two-list guard (unit test). Docs: BOINK_WRITES 3.4, BOINK_RUN_WRITES 3.3 and 3.4. Sizes: +61 B on every web row (60 B jsbench_tpl speed), all within budget.

- LC1: label context crosses the templates the engine compiles on its own (BOINK_CONSOLIDATE LC1, done; design `.tmp/design/lc1.md`; docs/BOINK_WRITES.md). A switch branch, a settled await part and a derive child are seeded with the label scope of their slot (`addEntry`; the scope text interned in the path table with no read bit, `Slot.ctx` bit 0 opaque, bit 1 bounded), so a relative read or write label there resolves as it would inline. Names cross, the default does not: at a child's root the empty label still reads all, unless the child is bounded (`View.effect`, which replaces `BRANCH_REPLY`). A slot right under a pair gets no context. `examples/stress.roc` `row_branch` writes `"/rows /sel"`. New `hostlib/engine/engine_context_test.zig`. Sizes: every web row +269 B (speed +305 B); budgets raised by user decision (measured + 1 %): counter 75,136, outer_tpl 73,920, jsbench_tpl 86,272, speed/jsbench_tpl 105,792. New row LC1b.

- SP4c: the tests/desktop harness suites run as specs (docs/BOINK_SPECS.md 6.9, BOINK_CONSOLIDATE SP4c, done). `scripts/spec-from-txt.py` has a `desktop` mode (the harness vocabulary; `key K N` as N `press` steps in chord names; host steps and harness-only verbs in `(only desktop ...)`; goldens from the repo root; `--first` for the lines where the harness took a selector's first match). 60 specs `tests/desktop/DIR/NAME.scm` with `(hosts desktop)` (m2 to m7, the work queue, perf/keys, sets/labels) replace 60 `.txt` and 59 `.expected` files; `scripts/desktop.sh`'s `UI` keeps m2/todos, the release host's own script. `scripts/spec-driver.sh`: `tests/desktop/*/*.scm` at `--opt speed` (the alloc limits' build), apps on the desktop platform, the spec host's `ops` flavor (`scripts/desktop.sh spec-ops`) and boink template directories, lines per spec directory (no same-name refusal), the todos mutants of `sets` and `allocs` (one more copy per update; an item-label toggle). The desktop spec driver (`specsteps.rs`, cargo feature `spec`): host-line files from the repo root, `BOINK_BLESS`, checks keep the current window, `allocs` keyed by the spec (`BOINK_SPEC_SOURCE`), `exit-heap`, a disabled fieldset's first legend enabled. `scripts/desktop.sh allocs` only records (`ALLOC_RECORD`); ci step desktop-test-2 runs `ui sets`. Same pass set (60 ui scripts against 60 specs and m2/todos); time of desktop-test-1/2/3 and spec-desktop 630 to 594 s. Stay `.txt` with reasons: m0, m2/todos, sched (SP4e), real, dev, perf tool inputs, the sets trace comparisons.

- AW13 part B: an item hole reads its bound paths alone on the op list too (html, macOS; docs/BOINK_TASK_WRITES.md AW13.8; BOINK_CONSOLIDATE AW13). `zig/boink/src/gen.zig` `readSet` has no `viewLowering()` gate: the op list's read masks no longer carry the lists around a hole, so a write of `rows[].n` calls only the holes that read `n`. The engine is unchanged. Calls: `rows_tpl_test` bump 7 to 1, tick 8 to 1; TodoMVC template edit 10 to 6, Escape 9 to 7. Goldens: 34 files in 19 web and macOS cases (masks and explain rows only). Sizes: outer_tpl and todomvc_tpl -1 B, every other row equal; `perf/sizes.tsv` updated.

- AW13 part A: on DVUI an item hole reads its bound paths alone (docs/BOINK_TASK_WRITES.md "AW13 result"; BOINK_CONSOLIDATE AW13, done for DVUI). `zig/boink/src/gen.zig` `readSet`: in the view lowering a hole reads `boundBits` alone, so `{row.n}` is in `/rows.n`, not `/rows /rows.n`, and a write of another item field (`rows[].q`, `todos[].done`) no longer calls it. A whole item still reads the list (`/rows`), an index `rows#`. The keys, `select=`, `each_with`, `{:else}`, `{@render}` and component props keep the lists around them. The op list (html, macOS) and the engine are unchanged. Calls: todos toggle 5 to 4 (the script 73 to 70), labels toggle 2 to 1, rows and items edit 2 to 1, index flip 22 to 18. `examples/dvui_tpl/rows` shows the whole row in its `{:then}` part (`{Str.inspect(row)}`). Goldens: `target_dvui_labels`, `target_dvui_await_item`, `target_dvui_window`, `target_dvui_anim`. Sizes: every row equals the record. New row SC1: the holes of one element share one read set on DVUI.

- Deployment recipes (`docs/RECIPES.md`, linked from the README; BOINK_CONSOLIDATE DP0 to DP5). New `examples/ssr`: SSR with hydration through a dual build, a library (`lib/`: `Page.boink` with a pure `init : Flags -> Model`, the line codec `Flags.roc`, the percent-decoder `Percent.roc`) built into a web client and imported by a basic-webserver 0.22.0 server that renders each request with `Html.render`, builds its model from the exact flags string it embeds, writes every `<` of the flags element as `\u003c`, caps the flags at 64 KiB (500), sends the CSP `script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'`, boots from a per-flavor `boot.js` (the test hook in the check one only) and reads `HOST`, `PORT` and `BOINK_WWW`; an `{#await}` on `/greet` renders its pending part on the server and starts its task once in the browser after hydration. `scripts/ssr.sh check|build|serve`. New `examples/spa`: a release SPA served by basic-webserver (the host serves `runtime.js`, `boot.js` and `app.wasm` with their MIME types; a path whose last segment has no `.` gets `index.html`, other paths 404, other methods 405); `scripts/spa.sh check|build|serve`. New `scripts/e2e-deploy.sh` (`zig build e2e-deploy`, ci step `e2e-deploy` in the default run): builds both examples, serves each flavor on a free port, runs their specs (`examples/ssr/specs`, `examples/spa/specs`) on the web runner, stops the server (SIGTERM, then SIGKILL after 5 s), and skips with a warning when `.roc-version` is not the nightly of the basic-webserver release. Spec steps for a page of an external server (docs/BOINK_SPECS.md 6.6): `web --base URL`, `(setup (page "/PATH"))`, `(setup (hosts web))` with a one-line skip on the other runners, `expect-status`, `expect-header`, `expect-body-has`, `expect-body-lacks`, `expect-hydrated`, `expect-adopted`; `examples/hydrate/specs`. docs/BOINK_SIGNALS.md: the stale line references of 4.4, 4.5, 6.5 and 6.6 (`hydrateFrom` is `runtime.js:917`). No shipped file changes.

- SP4b: the tests/dvui app scripts run as specs (docs/BOINK_SPECS.md 6.8, BOINK_CONSOLIDATE SP4b, done; row SP4e added). `scripts/spec-from-txt.py` has a `dvui` mode (script.zig's tokenizer; setup items `args`, `sim`, `file`; `dvui STEP` as `(only dvui-walk ...)`; `type` as `fill`; `key` as `press` with chord names; host lines grouped in `only` blocks; golden paths from the repo root). tests/dvui/scripts (23, `counter` as `counter_dvui.scm`) and tests/dvui/real (7) are `.scm` specs with `.verdict` goldens; their 30 `.txt` files are gone. `scripts/spec-driver.sh`: the DVUI drivers build and run every spec at `--opt speed` and `dev`, the walk also with the old walk's variants (`VARIANTS`: `BOINK_LAYOUT=dvui`, `BOINK_SCALE=2`, todos-look on todos_css.roc and with `BOINK_CSS_FULL=1`), 120 s a walk run, `SPECS=` for a quick run, two specs of one file name refused. `dvui-test-engine` keeps its unit tests, `dvui-test-walk` its template apps; `dvui-test-real` links the script apps with the spec host and its run.sh compares their verdict lines. `specsteps.zig`: host-line files from the repo root; the end checks IO threads and fds after a real run and an armed `checks`; on the walk the plays' clock is held across each step but `advance`, `until` and host lines. Same pass set (engine 16, walk 102, real 9 runs), the 22 `expect calls` equal; the five steps 526 to 473 s. tests/dvui/sched, window and boinktest stay `.txt` (reasons in 6.8). Sizes equal.

- IX1 steps 2 to 4: boink emits the index mark, so index holes stay fresh when items shift (BOINK_CONSOLIDATE IX1, done; design `.tmp/design/ix1.md`; the engine and compile step is 741fc1e). `zig/boink/src/gen.zig`: a hole, show, switch, `{#await}` key or component prop that reads an item's index (`{i}`) reads the index path `rows#` (`rows.tags#` for an inner list, one of the 64 path bits, all past the table), not the list; its each gets the index mark, a label scope right before the stored mark: op 7 `n` 1 `"# /rows#"` in the op list, `boink_scope("# /rows#", ...)` in the View lowering (DVUI, macOS, html part views), plus ` ^` on the eaches between an outer each and a node that reads its index. A hole that reads the item or one of its fields keeps the list bit; a handler that reads `i` gives no mark; an each over a part value gets none; a component's mark is `# /`. `boink explain` prints `reads rows#` and notes the keys row of a marked each. A task that reads `i` now starts again when its row shifts (its key holds `i`; TEMPLATES_DESIGN 4.3). Goldens: `tests/boink/window`, `tests/boink/m2`, `tests/boink/target_dvui_await_item` (`{i}` back in its part); all others byte-identical. New `examples/dvui_tpl/index` (dvui-tpl) and `examples/index_tpl` with `tests/e2e/index_tpl_test.roc` (e2e-templates part 2, now 11 apps); `examples/dvui_tpl/rows` shows `{i}`. Docs: TEMPLATES_DESIGN 4.3, 5.11 and 5.13, BOINK_WRITES 3.3 and 3.4, docs/dvui/TEMPLATES.md. Sizes equal the record.

- SW1b, BG1: the swap as an edit statement on DVUI, and no unused `m` in `boink_texts` (docs/BOINK_TASK_WRITES.md "SW1b and BG1 result"; BOINK_CONSOLIDATE SW1b and BG1, done). SW1b (a): the golden `tests/boink/target_dvui_await_item` uses `rows = rows.swap(0, 1)` in place of the named function `flip` (golden made again; `items.txt` swap 11 to 0 hole calls: the edit report moves the blocks with no keys call); `examples/dvui_tpl/rows` keeps `rotate` (a plain-write reorder, 9 calls) and has a new `#swap` button with 3 new steps in `rows.txt` (swap 0 calls, a bump of the moved row 1, swap back 0). (b) the `gen.zig` `armTokens` comment no longer says that the DVUI host drops kind 10. (c) arm reports for the view lowering are not built: `Template.lower` gives each `On` an empty `b`, so they need a core change, and the list-edit steps already call 0 holes. BG1: `partTable` names the model `_m` when no arm of a root table reads it (a template whose only text hole is an `{#each}`'s outer-fields hole got an unused `m`, and `boink build` failed on the warning); `env`, `d` and the other tables needed no change. New golden `tests/boink/each_outer_only` (roc check, roc test), which fails on the base `gen.zig`. Every other golden is byte-identical; sizes equal the record.

- AW12: the holes of a `{:then}`/`{:catch}` part in an `{#each}` are in the scope of what they read, not of the list around the await (docs/BOINK_TASK_WRITES.md "AW12 result"; BOINK_CONSOLIDATE AW12, done). `zig/boink/src/gen.zig`: `PartInfo.each_base` (the depth of the eaches around the await); in a part, `enclosingBits` counts only the eaches inside the part. A part hole that reads only part values (`{got}`) is in the part root `/@part`; one that reads an item field is in that path (`/rows.t`, not `/rows /rows.t`); the index and the whole item keep the list bit. The html part views (AW5) and the DVUI view lowering change the same way; components and the pending part do not. Hole calls: `examples/rows_tpl`, a bump of a settled row 10 to 6 (13 to 7 with the new `tick` button and `{row.t}` in the part; a tick calls 8); `examples/dvui_tpl/rows/rows.txt` bump 2 to 1, rotate 11 to 9; `tests/boink/target_dvui_await_item/items.txt` has a new part hole `{row.n}` (bump 2, swap 11). New unit test "await part in an each (AW12)"; `rows_tpl_test` steps `BumpCalls`, `Tick`, `TickCalls`. Changed goldens: `tests/boink/await` (`Users.roc`, `Users.explain.txt`) and `tests/boink/target_dvui_await_item`; every other golden is byte-identical. Mutants (part holes on the list scope, an item field out of a part's scope, the index out of a part's scope) killed. Finding F1: an index hole is stale after a drop self of an item before it (not new). Docs: BOINK_TASK_WRITES "AW12 result", TEMPLATES_DESIGN 4.3, docs/dvui/TEMPLATES.md await limits row. Sizes: every size equals the record. No core, engine, host or glue change.

- AW6.3d: `{#await}` in a boink component on DVUI (docs/BOINK_TASK_WRITES.md "AW6.3d result"; step 6.3d of `.tmp/design/aw63.md`). `zig/boink/src/gen.zig`: `AWAIT COMPONENT` removed from `analyseAwait` (no target rejects an await in a component; macOS has `AWAIT TARGET`); the golden `err_await_component` is removed. No other generator change: the component's view already takes the AW6.3 start, task and parts, and writes no labels. New golden `tests/boink/target_dvui_await_comp` (Child used at a root field and in each row; module, map, explain, roc check, roc test) with `comps.txt` in `dvui-tpl`, and the example `examples/dvui_tpl/cards` with `cards.txt` (a `{:catch}` part handler that restarts its use only, a prop every use reads).
- SP3e: typed parity checks as spec steps (docs/BOINK_SPECS.md 6.5, BOINK_CONSOLIDATE SP3e). New core steps `expect-css`, `expect-animating`, `expect-animations`, `expect-keyframes`, `expect-frames`, `expect-scroll`, `expect-entry`; `size`, `scheme`, `motion`, `wheel` and `expect-rect` are core steps now (the web runs them; native and DVUI refuse with named reasons). The web test clock (`platforms/web/www/test-clock.js`, test-only, 0 B in `runtime.js`) now also drives Web Animations and `requestAnimationFrame` (the clock of `tests/e2e/parity.mjs`); the web runner opens `?manual-time&bare` (`serve.mjs` drops the shared page's style), syncs the clock after each action, moves it in `until` as the desktop harness, and sets the viewport, media preferences and wheel through Playwright protocol calls roc-playwright 0.15.1 lacks (`Missing.call!`). The desktop spec driver maps each typed check to the harness check of the same meaning. Six parity scripts ported to `tests/parity/specs/*.scm` with goldens equal on web and desktop; spec-web and spec-desktop take them and kill one app mutant per check family on both runners (plus three test-clock mutants and a stand-in mutant on the web).
- AW6.3b, AW6.3c, AW6.3e: `{#await}` in a boink component on html (docs/BOINK_TASK_WRITES.md "AW6.3 result"; steps 6.3b, 6.3c, 6.3e of `.tmp/design/aw63.md`, decisions U2, U3). `zig/boink/src/gen.zig`: `AWAIT COMPONENT` only on DVUI (narrowed message, step 6.3d); a task may read a prop, and the prop names are in the default key (`Str.inspect((q, label))`); the task, `boink_await_K` (now a function of `scope, props`, one start per use), nested starts, the part tables, the part views, `boink_aw` and op 17 take `scope, props`; `boink_start` has no annotation in a component; a component's parts read all (no AW5 labels, no `/@part`; the use's place scope gives their labels) and their handlers are masked by `scope.modes`; the AW3 root-table rescan covers `scope` and `props`; an each over a part value takes `scope` (`d + scope.step`). New golden `tests/boink/await_comp` (Parent with two Child uses, one in an each; roc check, roc test with per-use keys and the law); `err_await_component` is now a DVUI run.sh case; unit test "await component (AW6.3)". New `examples/comps_tpl` and `tests/e2e/comps_tpl_test.roc` (e2e-templates part 2, `tests/e2e/parts.txt` part 2): mount 4 starts, `a.q` restarts use 1 only, `title` the item uses only, a part drop and `a.n` start nothing, a drop cancels 1 task with no stale settle, the law after each step. Mutants killed: task env `[]`, prop out of the key, no `d + scope.step`, dedup of `boink_comp` arms, settle not threaded (e2e); part `On` without the mask (golden only; equivalent on web). Docs: TEMPLATES_DESIGN 4.3, README await limits, docs/dvui/TEMPLATES.md, BOINK_CONSOLIDATE AW6.

- AW9.4: the AW9 docs (docs/BOINK_TASK_WRITES.md "AW9 result", which links the AW9.1, AW9.2 and AW9.3 results). README: the `{#await}` limits row no longer lists an item task in a `{:then}`/`{:catch}` part or on DVUI as `AWAIT TASK` (finding F5). BOINK_TASK_WRITES: the 4.1 row "When `t` reads its inputs" (DVUI since AW9.3) and the 4.3 Template row (boink's start binds the task; on web the host's `startAwait` sets the task owner). BOINK_CONSOLIDATE AW9: 9.4 done; left: `examples/dvui_tpl/rows` (desktop session). Finding F4: on the html op list a write of another item field (`rows[].n`) calls the item task's key hole once, with no start (the key's read set has `rows`, and the write mask of `rows[].n` has the list bit); in a view it does not (AW9.3 scope). Checked on `examples/rows_tpl` on the check host: a `bump` of a settled row calls 10 holes, 9 with the part's `{got}` made static, 6 starts before and after. The stale AW6.2 comment in `lowerAwait` now says so (comment only). Known gap recorded: the owner of a nested task is not tested on web; it needs a host-side check. No code, golden or size change.

- AW6.3a: the settle interface for components, D1 by a measured ladder (docs/BOINK_TASK_WRITES.md "AW6.3a result"; step 6.3a of `.tmp/design/aw63.md`, decision U1). `zig/boink/src/gen.zig`: every component's `ops` takes a 5th parameter, the settle (`boink_template = |scope, props, boink_cx, boink_st, _boink_settle!|` when nothing in it settles); a template that uses a component names the settle of its `ops` and gives it through `boink_list`/`boink_tmpl` and `boink_comp` to `Tag.ops(..., boink_cx, boink_st, boink_settle!)`; a component that uses a component passes its own on, also in a switch branch. Ladder (release-ops, `--opt=size`): `examples/parts_tpl` 107,841 B and the `tests/boink/m2` app 114,105 B before and after (+0 B); every recorded row of `perf/sizes.tsv` equal; so D2 (sibling scan) was not built. Goldens `tests/boink/m2/Shop.roc`, `tests/boink/m2/Counter.roc`; unit test "component settle (AW6.3a, D1)". `scripts/perf-record.sh` measures `web/size/parts_tpl.wasm`, recorded with no budget (`NOBUDGET`, decision U5). No component can have an await yet (`AWAIT COMPONENT` stays until 6.3b). sizes --update: the new row parts_tpl 107841, budget -.

- AW9.3 (boink part): an item task in an `{#await}` on DVUI (docs/BOINK_TASK_WRITES.md "AW9.3 result"; step 9.3 of `.tmp/design/aw9.md`). `zig/boink/src/gen.zig`: `lowerAwait` accepts a task that reads an `{#each}` item, its index or `selected` in the view lowering (root and in a `{:then}`/`{:catch}` part); the AW9.2 start binds the item from the call. New `AwaitInfo.scope_deps`: in a view (DVUI, and a part view on html) the label scope of an item task's default key is the paths its task reads (`/rows.q`), not the lists around it, so a write of another field of the item (`rows[].n`) does not call the key hole; `boink explain` has a `scope` row for it. `AWAIT TASK` is a guard that no template reaches (a prop is only in a component, after `AWAIT COMPONENT`; handler names only in a handler), so its golden `err_await_task` is removed. New golden `tests/boink/target_dvui_await_item` (module, map, explain, roc check, roc test) and its script `items.txt` in `dvui-tpl` (`build.zig` `addDvuiTpl` entry `items`): 3 rows and a nested item task in each `{:then}` part, each bound to its own row (requests); `bump` of a pending row 1 call, of a settled row 2 (its label and the part's `{got}` in `/rows`); swap starts nothing; `edit` restarts only its row, then the nested task; drop cancels an outer and a nested task; no stale settle (`canceled=7 dropped=7`); law after each step. Only `tests/boink/await/Users.roc` changes in the other goldens (2 scope strings). Mutants killed: a DVUI start that binds item 0, no item-path key scope.

- AW9.2: an item task in an `{#await}` part; every task binds at its start (docs/BOINK_TASK_WRITES.md "AW9.2 result"; step 9.2 of `.tmp/design/aw9.md`, Q2 yes). `zig/boink/src/gen.zig`: `boink_start` takes the start's `boink_m, boink_env, boink_d` and binds the task before `ctx.run!` (`boink_task! = boink_t(boink_m, boink_env, boink_d)`), so a task of the model also binds at the start (no `io.read!`); every task function takes `|vs..., m, env, d|`; the start of an await in a part passes the call's `m, env, d` (`|m, env, d| boink_task_K(boink_v0, m, env, d)`), so a task in a `{:then}`/`{:catch}` part may read an `{#each}` item, with the item paths in its default key as AW6.2; `boink_await_K` is a real start for item tasks (the no-op start and its stale comment are gone), so `TestHost` and `Template.lower` start them too; `boink_aw` has one form. `AWAIT TASK` keeps the prop and handler-name message and the DVUI item message (step 9.3), whose reason now says the view lowering has no key scope for item paths yet. Tests: unit test "await item (AW6.2, AW9.2)" (root and in-part item tasks, DVUI error); golden `tests/boink/await` with an each over `team` in a part (`t.id`) and an await in a part in an each reading the outer item (`u.id`); `err_await_task` is the DVUI case (run.sh, `messages.dvui.txt`; `--target=html` compiles it); `examples/rows_tpl` has 4 rows and a nested `{#await |io| look!("${row.q}/2", io)}` in each row's `{:then got}`; `tests/e2e/rows_tpl_test.roc`: 6 starts at the mount (nested bound to their own row), a drop cancels an outer task and a nested task with no stale settle, a swap starts nothing (0 calls, 0 keys), a write of `row.q` restarts the outer task then the nested one, the law after each step; a probe of bind at start (Q2): the `late` click shows an `{#if}` await with `key={"probe"}` and starts, in the same handler, a task that writes `tag` before the await's task takes its first step, and the await shows the value of its start (`tag []`). Mutants: part start env `[]` and `await_box` env `[]` killed by rows_tpl_test; item paths left out of the in-part key killed by the unit test; nested owner the root block (core `Ctx` block) recorded equivalent on web (the host's `startAwait` sets the owner); Q2's `io.read!` killed by the probe (`tag [late]`). Only await goldens change. Core, engine, hosts, glue and build.zig are unchanged. Gates on 497efcb: boink-test (217 PASS), boink-lsp-test (0 failed), e2e-templates-1 (16) and -2 (9), e2e-web-2 (33 of 33), dvui-tpl, sizes (every size equals the record).

### SP3c: the spec driver on the DVUI walk (docs/BOINK_SPECS.md 6.4; typed parity checks designed, 6.5)

- Specs (`packages/spec`): a fifth runner `dvui-walk` (`Step.Host` `DvuiWalk`, its app the dvui one). `Step.dvui_walk_runs`: the DVUI driver's steps plus `focus`, `pointer-move`, `expect-focused`, `expect-visible`, every `press` key and `scheme`. The old `dvui STEP` line is `(only dvui-walk ...)`; `(host dvui ...)`, `(host hover ...)`, `(host expect focused ...)` and `(host scheme ...)` are errors that name the spec step.
- DVUI walk spec host `platforms/dvui/host/main_walk_spec.zig` (DVUI's testing backend, `use_dvui` and `spec_steps`): `specsteps.zig` runs every action through DVUI's widgets with `script.Dv.spec`, which shares the script verbs' code (`click`, `toggle`, `type`, `submit` and `pick` now call `clickFor`, `typeOver`, `submitAt` and `pickKey`). The walk's verbs, the window verbs of widgets 3 included, run as host lines. On both DVUI drivers, what the script driver prints beside a step goes to standard error. Test-only: the release hosts take the stub `Dv` and pay 0 B.
- Gate `zig build spec-dvui-walk -Ddvui` (ci step `spec-dvui-walk`): the new `tests/dvui/specs/walk.scm` (24 steps on `tests/dvui/apps/spec_walk.roc`), and counter, timers, spec_controls, tasks and real with the other runners' lines (`tasks.scm` and `real.scm` name `dvui-walk` in their `only` blocks). Three mutants are killed: the counter without +1, the timer of 5 s, and the key handler logging another key. The goldens `NAME.dvui-walk.verdict` are for the specs that the walk refuses.
- Sizes: DVUI headless `libhost.a` 3674062 B on the base and with the change (0 B). Web rows are unchanged. No desktop file changed.
- Not built: typed parity checks (BOINK_SPECS 6.5, row SP3e).

### SP3b: every `.txt` line has a spec target on the desktop and DVUI drivers (docs/BOINK_SPECS.md 6.3)

- Specs (`packages/spec`): the step `(host VERB ARG...)`, a line of the host's own script vocabulary in an `only` block, emitted with every word quoted and its `@n` bare, so the drivers' tokenizers see the old line; `Step.host_typed` refuses a host line whose verb has a spec step and names the step; `until` repeats a host check. Navigation, ports and `initial-location` are refused on the desktop and DVUI for good (`Step.setup_refusal`); the refusal texts name what is not built yet.
- Desktop driver: setup `seed` (the task layer's simulation) and `file`; `(host real)` first; advance (the simulation's clock, then the animation clock), until, expect-tasks, expect-document-title, and wheel, drag, expect-rect and bench wheel on a spec locator.
- DVUI driver: setup `seed` and `file`; advance, wait, until, expect-tasks, press Enter, host lines through `script.Run.step` (now `pub`).
- `\r` in quoted words: decoded by the spec hosts' tokenizers only (cargo feature `spec`, root `spec_steps`), so the release hosts keep their bytes.
- New specs: `tests/spec/specs/timers.scm` (all four runners), `tests/dvui/specs/tasks.scm` and `real.scm` (desktop and DVUI), `tests/desktop/specs/pointer.scm` (desktop); `scripts/spec-driver.sh` takes `tests/desktop/specs` and kills a second mutant (a 5 s timer).

- AW10: a Roc gap in type inference in `{#await}` parts, and a boink change that avoids it. In an `{#each}` over a part value, holes that read two fields of an item (`{h.name}` and `{h.id}`, or `{h.name}` and `h.id == picked`) failed `roc check` with "missing method to_str". The cause is in Roc (nightly 2026-11-15-f25da45): a function with no annotation gives one field of a record to a function with a `where` clause (`boink_str(h.name)`) and reads another field; a lambda in a second function with no annotation calls it, and that function also reads a field of the record. Then the `to_str` constraint of the field never resolves. The tables of a part have this shape, because the type of the part value is known only where the part is used. Repro with no boink: `.tmp/aw10/repro/Repro.roc` (17 lines; nothing filed upstream). boink change (gen.zig `partStr`): in the tables of a part, the text of a hole is the method call `e.to_str()` (`(e).to_str()` for an expression that is not a lower-case name or field path), not `boink_str(e)`; the root tables keep `boink_str`. New golden `tests/boink/await_each_fields` (`class:on={h.id == picked}`, `{h.name} #{h.id}`, `{#if h.id == picked}`); the goldens `await`, `await_each`, `target_dvui_await` and `target_dvui_await_each` changed only in the part tables' texts. For a generic `<script>` function on an item field in a part, annotate the function with concrete types or give the whole item to a typed helper (`is_picked : Hit, U64 -> Bool`); a typed helper on the field (`same(h.id, picked)`) does not help. Docs: TEMPLATES_DESIGN 4.3 (rule "Texts in a part", limit "A Roc gap in type inference"), BOINK_TASK_WRITES "AW10 result" and row AW6.4.6, BOINK_CONSOLIDATE row AW10 (done). Gates on a461e24 + AW10: boink-test (216 PASS, 0 FAIL), boink-lsp-test (0 failed), e2e-templates-1 (16/16), e2e-templates-2 (8/8), sizes (every size equals the record); on 5581966 + AW10 (rebased after AW9.1, goldens generated again): boink-test (216 PASS, 0 FAIL), boink-lsp-test (0 failed), e2e-templates-2 (8/8), sizes (every size equals the record). Mutant (the part branch of `wrapped` removed) killed: the `await_each_fields` golden differs and `roc check` of its output gives 6 errors.

- CI3: the port-taking test steps pick free ports. New `scripts/free-port.sh` (`[COUNT [BASE]]` prints the first run of free ports; `--check P [COUNT]` fails with "port N is in use (pid P)"). `scripts/ci.sh` passes a free port to e2e-web-1/2, spec-web, e2e-templates-1/2, l3-sets (3 ports) and dev-web (2 ports) when the step starts; l3-sets, dev-web, e2e-web, boink-e2e and spec-web fail at once naming a held port. Tests unchanged. Gates: l3-sets passes with 8791 and 8788 held (ran on 8792); spec-web with 8788 held.

AW9.1: the view's await start gets the model, env and depth of its call (docs/BOINK_TASK_WRITES.md "AW9.1 result"; step 9.1 of `.tmp/design/aw9.md`, option A). `View.Await`'s start is `(s, List(U64), U64, Str, Ctx(s), (View(s) => {}) => {})`, in the argument order of `Ctx.Act`; `View.await` ignores the three. `Template.await_box` passes the `Call`'s model and env (depth 0), as `act_box` does; `Lift`'s `Await` arm reads the part with `get(s, env, d)`, passes `d + step` and zooms the `Ctx` at the real depth (AW1 zoomed at 0), with `get` and `step` taken at lift time (the smaller of the size ladder's variants); `TestHost.settle!` passes the model and the env of the await's block. boink's generated await code follows with no change in behaviour: `boink_start` and the no-op `boink_await_K` take `_boink_m, _boink_env, _boink_d` first, and `boink_aw` passes `Box.unbox(boink_c.model), boink_c.env, 0`; the await goldens `await`, `await_each`, `target_dvui_await` and `target_dvui_await_each` change, no other golden. `tests/e2e/await_block_test.roc` steps 15 to 18: a raw `View.Await` whose start reads its item from `(m, env, d)` in a flat each and in an each in an each settles each item's own part, the law after each; `await_swap_test` calls its starts with the new arguments (0, 10, 3, 1 unchanged). No engine, host, glue or `ops` change. Sizes: template apps equal the record; todomvc -96 B, stress +135 B, the other L3 apps +0 B; lambda-set pairs (todomvc, stress, jsbench, speed `--debug`) 7, 11, 1 against 8, 12, 1.

- E2T (CI2): `scripts/boink-e2e.sh` runs in two parts, so each part is a job under the 600 s cap. The env `BOINK_E2E_PART=1` builds `examples/todomvc_tpl` and runs the 16 TodoMVC tests; `BOINK_E2E_PART=2` builds the other 8 template apps and runs their 8 tests; no selector runs all 24, as before. Another value fails with exit 2. Each part builds only its own apps. build.zig has the steps `e2e-templates` (all 24, one job), `e2e-templates-1` and `-2` (an empty `BOINK_E2E_PART` on the full step), and scripts/ci.sh runs the two parts as steps `e2e-templates-1` and `-2` (skipped without Playwright). Docs: TEMPLATES_DESIGN 3.1 and the gate table. Gates (capped, `BOINK_E2E_PART=<n> zig build e2e-templates`): part 1 16 passed (175 s), part 2 8 passed (109 s).

- AW8: better boink error hints. A template binder (an `{:then}`/`{:catch}` part value, an item, an index, a key, a constant) named like a name of the generated code is NAME CLASH with the role of that name and another name: "`d` is a name of the generated code (the item depth parameter of the hole functions): name the value differently, for example `d_value`." Before, the message was "`d` is already bound here". A `boink_` name has its own message. A handler parameter with a generated name (`|ctx|`, `|ev|`) names the role too and suggests `<name>_arg`. ONE ROOT for a body that must be one node (the pending, `{:then}` and `{:catch}` parts of an `{#await}`, `{#if}` branches, `{#key}`, an `{#each}` item) gives the number of roots and "Wrap them in one element, for example `<div>...</div>`." New error goldens `tests/boink/err_await_name_d` and `err_await_two_roots`; no other golden changed. Mutants (each hint reverted) killed. Docs: BOINK_CONSOLIDATE row AW8 (done), BOINK_TASK_WRITES AW3 errors table. Gates on ebcfab9 + E2T + AW8: boink-test (213 PASS, 0 FAIL), boink-lsp-test (0 failed), e2e-templates parts 1 (16/16) and 2 (8/8); 2 mutants killed. Applied with git apply --index (without E2T, which the desktop session lands as CI2).

AW6.2: a task that reads an `{#each}` item (docs/BOINK_TASK_WRITES.md "AW6.2 result"; steps 6.2a and 6.2b of `.tmp/design/aw5-aw6.md`, decision D3: bind at start). `zig/boink/src/gen.zig`: `lowerAwait` accepts a task that reads an item, its index or `selected` in the op list; the task function takes `m, env, d` and reads the item in its prelude; `boink_aw` matches in the start box, so an item task's arm binds from the host's call: `boink_start(|_| boink_task_K(Box.unbox(boink_c.model), boink_c.env, 0), ...)`, owned by the item's pending block (a removed item cancels its task). The default key is `Str.inspect` of the model names and the item paths the task reads (`Str.inspect(row.q)`, read set `rows.q` and the lists around it). In a `{:then}`/`{:catch}` part and on DVUI it stays `AWAIT TASK`, with a message that names the reason; the view's start of such an await starts no task (the view knows no env; a template app runs the op list). A template with no item task keeps its output. Tests: unit test "await item (AW6.2)"; `tests/boink/await` with an item await reading `u.id` (keys `["1", "1/0", "", "5"]`, law); `err_await_task` is now an item task in a part; new app `examples/rows_tpl` and `tests/e2e/rows_tpl_test.roc` (in `scripts/boink-e2e.sh` and part 2 of `tests/e2e/parts.txt`): 3 starts, a drop cancels 1 task and nothing settles after it, a swap starts nothing (0 calls, 0 keys), a field the task does not read starts nothing, a field it reads restarts only its row, the law after each step. Mutants killed: env `[]`, item paths left out of the key, the root block as the owner. Docs: BOINK_TASK_WRITES 4.1 (when a task reads its inputs, D3) and "AW6.2 result", BOINK_CONSOLIDATE row AW6, TEMPLATES_DESIGN 4.3 (start rule, errors row, limits row), README (task rule, limits row), docs/dvui/TEMPLATES.md (limits row). Core, the engine, the hosts and build.zig are unchanged. Gates on b22b936: boink-test, boink-lsp-test (0 failed), e2e-templates in two capped parts (the single job hit the 600 s cap; split is a finding), e2e-web-2, dvui-tpl, sizes (every size equals the record); mutants killed. Applied with git apply --index --3way on 0b4b06e (only macOS and docs commits in between).

AW6.4: a read-only `{#each}` over the value of an `{#await}` part (docs/BOINK_TASK_WRITES.md "AW6.4 result"; step 6.4 of `.tmp/design/aw5-aw6.md`, decision D4). `{:then hits}...{#each hits as h (h.id)}...{/each}` is no longer the error `EACH SOURCE`. `zig/boink/src/gen.zig`: a place root `part` (the part value, a parameter of the part's tables); the item accessor `boink_item_K = |boink_vP, env, d| List.get(boink_vP, env.get(d) ?? 0) ?? crash ...` reads the value by the item's env index (`List.get`, as the value's type is known only where the part is used), an inner each over a list in the item too; the keys hole and the holes that read only the item read nothing a write changes (read set 0, the part scope `/@part`). The analysis numbers the parts as `lowerAwait` does, so the each knows its part. Errors `AWAIT EACH` in an item of such an each: a write to the item, `drop`, `bind:`, `select=`, `window=`, `ctx` (zoomed to the item), a component's `state=` of the item. Fix: the env and depth parameters of the root handler table in a template with awaits are `_env, _d` when only part arms use them (the suffix match missed `ev`). Works in the HTML op lowering and the DVUI view lowering. Tests: unit test "await each (AW6.4)"; goldens `tests/boink/await_each` (an each over the part value with a handler, an outer field, an inner each, `{:else}`; roc check, roc test) and `tests/boink/target_dvui_await_each` (run.sh: DVUI module, explain, roc check, roc test); error goldens `err_await_each_write` (was `err_await_each`), `err_await_each_bind`, `err_await_each_select`, `err_await_each_ctx`. `examples/search_tpl`: the short form's part shows a list (`words!`) with an each over the part value; `tests/e2e/search_tpl_test.roc` `CountCalls` checks `calls|keys` "2|0" after `inc`. Docs: BOINK_TASK_WRITES "AW6.4 result", BOINK_CONSOLIDATE row AW6, TEMPLATES_DESIGN 4.3 (rules row, errors row, limits row), README limits row, docs/dvui/TEMPLATES.md limits row. Gates on b22b936: boink-test, boink-lsp-test (0 failed), e2e-templates in two capped parts (the single job hit the 600 s cap; split is a finding), e2e-web-2, dvui-tpl, sizes (every size equals the record); mutants killed. Applied with git apply --index --3way on 0b4b06e (only macOS and docs commits in between).

macOS handover decisions (2026-11-28): `boink_engine.h` names slot kinds 16 and 17 (`BOINK_SLOT_DERIVE`, `BOINK_SLOT_AWAIT`; a test pins them to the engine); the leftover `hint_quiet` is gone from the macOS adapter and the `macos-ops` experiment; plan row T17s (a macOS `.scm` spec runner, O10 answered yes), rows MC1 and MC2 in docs/BOINK_CONSOLIDATE.md.

AW6.1b: a DVUI template app with `{#await}`, run on the DVUI host (docs/BOINK_TASK_WRITES.md "AW6.1b result"; step 6.1b of `.tmp/design/aw5-aw6.md`). New example `examples/dvui_tpl/search` (`Search.boink`, `app.roc`, `search.txt`): a search keyed by `query`, a `{:then}` part with a handler that restarts a nested `key=` await, a `{:catch}` part, the short form, `Ctx` handlers (`ctx.run!` of a task that writes `count`) in the pending and the settled part, and an await in `{#if}`. `search.txt` checks after each step `expect calls`, the task counters and the law: an unrelated write 1 call (no key hole), a write of a field the part reads 1, the part's handler 2 (the nested key and its new pending part), a key change 2 and the slow task canceled and never settled, the `{:catch}` settle 1, the short form 1, a `Ctx` handler's write all (9 calls in the settled part, 6 in the pending part), the `{#if}` hidden while its task runs (the task canceled, no settle, nothing left at the end). `build.zig` `addDvuiTpl`: the app `search` and the target `loads` (`tests/boink/target_dvui_await/loads.txt`) run in `dvui-tpl`. Docs: docs/dvui/TEMPLATES.md (the example, the `Ctx` handler calls), BOINK_TASK_WRITES "AW6.1b result", BOINK_CONSOLIDATE row AW6. boink, core, the engine and the hosts are unchanged. Mutant killed: the DVUI host's `startAwait` with no `ACT` (`search.txt` line 84). Gates on 7c53060: dvui-tpl (with search and loads), dvui-test-sched, dvui-check, dvui-test-engine, boink-test, test, sizes (every size equals the record). 1 mutant killed.

AW6.1a: `{#await}` in DVUI templates (docs/BOINK_TASK_WRITES.md "AW6.1a result"; step 6.1a of `.tmp/design/aw5-aw6.md`). `packages/dvui/boink.zon` sets `.awaits = true`, so `{#await}` is no longer the error `AWAIT TARGET` on DVUI (macOS keeps it). In the view lowering (`zig/boink/src/gen.zig`, `viewScope`) the view has `Await(key, pending, boink_await_K)` in a label scope of the key's read set (`/key`), so only a write of a field the key reads calls the key hole; a key that reads nothing (the short form, a constant `key=`) is in `/@part`, so no write calls it (`boink explain` row `scope  {#await} key`). The part views are the AW5 part trees with `View.node`: the root in `/@part`, a scope per text hole, handler labels; no op list on DVUI (D7). An element with a `Ctx` handler is in the root scope in the whole view lowering, not only in a part (no existing DVUI output changes). `AWAIT TASK` for a task that reads an `{#each}` item names the target ("not built yet on the dvui target"); `tests/boink/err_await_task` takes the new message. The unit check "the view lowering has no await" is now the positive test "await on dvui (AW6.1a)"; schema test updated. New golden `tests/boink/target_dvui_await` (run.sh: module, map, explain, `roc check`, `roc test` with the render law of the pending parts; `loads.txt` on the headless DVUI host: `click #other` 1 hole call, `click #inc` 1, `click #retry` 2, a new key 2, the settles 4 and 1, the law after each step). Docs: docs/dvui/TEMPLATES.md (a new section `{#await}` on DVUI with its limits), README and TEMPLATES_DESIGN 4.3 limit rows, BOINK_SCHEMA (`awaits`), BOINK_TASK_WRITES "AW6.1a result", BOINK_CONSOLIDATE row AW6. Core, the engine, the hosts and build.zig are unchanged. Mutants killed (4): no key scope, a part without `/@part`, a constant key in no scope (each by `loads.txt`), the `Ctx` rule only in parts (unit test). Gates on 8954ac7: boink-test, boink-lsp-test (0 failed), e2e-templates 23/23, dvui-tpl, dvui-check, the dvui-test run of loads.txt (7 events, law after each), sizes (every size equals the record). 4 mutants killed. Applied with git apply --index.

### SP3: the desktop and DVUI drivers read the canonical spec lines (docs/BOINK_SPECS.md 6.2)

- Specs (`packages/spec`): `Emit.driver` gives a desktop or DVUI driver its input: the runner's step lines with only its app and each step's place in the `.scm` (` # L:C`), or the runner's verdict lines when it runs nothing (a parse error, a refused step, no app of its vocabulary). `tests/spec/emit.roc --host H --driver --out DIR` writes NAME.txt or NAME.refused. A spec names one app per view vocabulary, `(app PATH)` and `(app PATH dvui)` (`Step.view_of`, `Step.app_for`); the native and web gates take the html one. `Step.desktop_runs` and `Step.dvui_runs` list the steps each driver reads and `Step.refusal` refuses the others ("the HOST driver reads it from SP4 on", effects "come with SP4"); each spec they refuse has a `NAME.desktop.verdict` and `NAME.dvui.verdict`.
- Desktop: `app --boink-spec FILE` (`platforms/desktop/host/src/specsteps.rs`, in `uiscript`) runs the lines on the headless Blitz harness, one verb per step, with role locators from Blitz's AccessKit tree, and prints the verdict lines. Cargo feature `spec` only: `scripts/desktop.sh spec-host` builds it into `platforms/desktop/targets/spec/` with `platforms/desktop/spec.roc`.
- DVUI: `<app> --boink-spec FILE` (`platforms/dvui/host/specsteps.zig`, on the engine-only script driver): roles from the node kinds as DVUI gives AccessKit, css through DVUI's selector engine with the HTML type aliases. Only the spec host has it (root `main_spec.zig`).
- Gates: `zig build spec-desktop` and `zig build spec-dvui` (`scripts/spec-driver.sh`; ci steps spec-desktop, spec-dvui). `examples/counter/specs/counter.scm` gives the same verdict lines on all four runners (11 of 11) (DVUI runs `examples/counter/dvui.roc`); new `tests/spec/specs/fields.scm` passes on native, web and desktop, new `tests/dvui/specs/spec_controls.scm` (`tests/dvui/apps/spec_controls.roc`) on DVUI; a counter without +1 fails on both drivers.
- `scripts/desktop.sh`'s compiler-rt check (`unit`) takes the engine the plain host links (its build script's out dir, from cargo), not the newest `libboink_engine.a`: the spec and dev hosts build their own, and after `spec-host` the newest one is not the plain host's.
- The old `.txt` scripts and their drivers are unchanged (SP4 moves them to specs).

AW5: the sets of a settled `{#await}` part (docs/BOINK_TASK_WRITES.md "AW5 result"; option B2 of `.tmp/design/aw5-aw6.md`, decision D1). boink writes label scopes and handler labels into the view of each `{:then}` and `{:catch}` part, which the platform lowers at the settle (`zig/boink/src/gen.zig` only: `part_tree`, `partLit`, `viewScope`, `emitKid`, `emitAwaits`): the part root is in the scope `/@part` (no field write changes it, so a hole that reads only part values is not called by a write); labels are absolute; each direct text hole of a part has its own scope, the attribute holes of one element share the union; each handler states its labels (`click /retry`, `/` for writes-all); an await in a part has a scope of its key's read set; an element with a `Ctx` handler is in the root scope, so the handler's replies write all. The root view and the op list are unchanged (every golden with no await is byte-identical). `boink explain` drops `part_why`: part rows give their sets, and a `scope` row marks each part root. Engine: a test only (`hostlib/engine/engine_await_test.zig`, B4): a scope around a text hole between static texts keeps the HTML tree; another field's write calls 0 part holes, `count` 1. `tests/e2e/search_tpl_test.roc`: `CountCalls` 4 to 2, `RetryPending` "Searching fail|5" to "Searching fail|2"; `settles_test` unchanged. Goldens: `tests/boink/await` (view, map, explain); the LSP hover test of a part hole wants its set. Docs: BOINK_TASK_WRITES "AW5 result" and section 5 row AW5, BOINK_CONSOLIDATE row AW5, TEMPLATES_DESIGN 4.3 (the sets row, the explain row), README (a rules row, the limits rows). Gates (`.tmp/aw5/*.res`): boink-test pass, boink-lsp-test pass, engine tests 97/97, e2e-templates passed 23 failed 0, e2e-web-2 pass (31/31), desktop-host pass, sizes: every size equals the record. 8 mutants killed (`.tmp/aw5/mut-*.res`). Gates: boink-test, boink-lsp-test (0 failed), engine_await_test 97/97, e2e-templates 23/23, e2e-web-2, desktop-host, sizes (every size equals the record). 8 mutants killed. Applied with git apply --index.

AW6a: `{#await}` on the macOS schema is the error `AWAIT TARGET` (design `.tmp/design/aw5-aw6.md` 4.3 row 6.5a, decision D5), not a pending part that never settles. New schema field `awaits` (`zig/boink/src/schema.zig`, default `true`; a frontend's own field, an included schema cannot set it); `packages/macos/boink.zon` and `packages/dvui/boink.zon` set `.awaits = false`; `analyseAwait` in `zig/boink/src/gen.zig` tests the field in place of `viewLowering()`. Tests: schema unit test "awaits (AW6.5a)", gen unit test "await target (AW6.5a)" (macOS `{#await}` gives `AWAIT TARGET` with the schema name; the same template with no await compiles on macOS; html compiles the await). The `target_macos` goldens are unchanged. Docs: `docs/BOINK_MACOS_HANDOVER.md` (the await note), `docs/TEMPLATES_DESIGN.md` 4.3 limits row, README limits row, `docs/BOINK_SCHEMA.md` 20.1 (the field), `docs/BOINK_CONSOLIDATE.md` row AW6 (6.5a done). Gate: boink-test pass (.tmp/aw5/boink-test.res). Mutant (the field ignored, the old `viewLowering()` test) fails the gen unit test (.tmp/aw5/mut-s1-field-ignored.res). Gate: boink-test pass (target_macos goldens equal); mutant (field ignored) killed by the gen unit test. Applied with git apply --index.

AW4: docs for `{#await}` (docs/BOINK_TASK_WRITES.md section 5 row AW4). `docs/TEMPLATES_DESIGN.md` 4.3: the `{#await}` rows match what was built (the view node `Await(key, pending, start)` and op 17, the short form, a separate row for the default key, `key=` after the task, every error with its golden, `NAME CLASH` added), then a rules table (start, write set, same key, new key, other cancels, canceled task, settle, parts kept by shape, stale settle guarded by cancellation and not by the render law, render law, sets of a settled part, retry, nested awaits, dev mode after AW3b, `boink explain`) and a limits table that points to the plan rows AW5 (precise sets for settled parts) and AW6 (await in components, `{#each}` items, DVUI and macOS). README: a new section "Promises: `{#await}`" after "Windowed lists", with the example of `examples/search_tpl`, a rules table, a limits table (AW5, AW6), the L3 form `Html.await` and links to the design and result sections. `docs/dvui/TEMPLATES.md`: `{#await}` is the error `AWAIT TARGET` on DVUI; use the L3 `View.await`. `docs/BOINK_MACOS_HANDOVER.md`: on macOS boink accepts the block, but nothing settles and the pending part stays. `docs/BOINK_LAYERS_AND_TEMPLATES.md` and `docs/BOINK_HANDLER_BODIES.md` list `{#await}`. `docs/BOINK_TASK_WRITES.md` 4.2 and 4.3 take the AW2, AW2c, AW3 and AW3b results (desktop and DVUI lower with `lower_await_checked`, parts kept by shape, the engine cost as measured, the dev swap keeps the task); rows AW3 and AW4 of section 5 and row AW4 of `docs/BOINK_CONSOLIDATE.md` updated. Links checked: 32 relative links and anchors in the 8 touched files, 0 broken; 13 repository paths in the added code spans, 0 missing (`.tmp/aw4/links.res`). Docs only: no build, no test. Gate: links check, 32 links and anchors and 13 paths, 0 broken (.tmp/aw4/links.res). Applied with git apply --index --3way.

AW7: the tree-sitter grammar of `.boink` parses every template (docs/BOINK_CONSOLIDATE.md AW7). The grammar check (`editors/tree-sitter-boink/test/run.sh`, ci step `grammar`) failed on 9 files, with the same failures on a29219c. Causes and fixes in `editors/tree-sitter-boink/grammar.js`: a method name that is also a template keyword (`ctx.at(...)`, `x.as(...)`) ended the expression, because the keyword tokens `at` and `as` (of `{@render ... at ...}`, `{#each ... as ...}`) had parse actions in the shared expression states; a dotted name (`.at`, `.run!`) is now one token, so only a keyword with no dot before it ends an expression (examples/writers_tpl, tests/boink/writers, err_place_ctx, err_place_item, err_place_name, err_place_overlap). An attribute took one modifier; it now takes any number (`out:fly|global|always`; anim_always, anim_directives). The `{#each}` options allowed each option once; they now repeat, because a second `window=` is boink's error EACH and not a syntax error (err_window_option). No file is excluded from the check. `src/` regenerated (`run.sh --generate`, ABI 14). New corpus cases: more than one modifier, keyword method names in a hole and in block tags, a second each option. The queries and the Zed copies are unchanged. Gates: grammar check exit 0 (corpus 20 of 20, 129 templates with no ERROR or MISSING node, queries, Zed copies). The LSP does not use the grammar, so boink-lsp-test is not a gate. Mutant: no dotted-name token, the check fails (2 corpus cases, 6 files). Gate: grammar check exit 0 (.tmp/ts9/grammar.res); mutant (no _field token) fails it. Applied with git apply --index.

AW3b: the dev swap takes op 17 (docs/BOINK_TASK_WRITES.md AW3.6). Engine (`hostlib/engine/engine.zig`, 6 lines): `devFind` has a kind `await_` (an `AWAIT` op with the same await number `j`), its `text` kind also finds an `AWAIT` op by its key hole `i`, and `devSwap` gives a new op 17 the key hole and the start box of the running build, so a markup edit of a template with an `{#await}` swaps with no build and the await keeps its task. boink (`zig/boink/src/markup.zig`): the guard that made an await in the root list a build goes; op 17 maps its key hole, and its await number must be in the running build, else the edit is a build. Tests: `engine_dev_test.zig` "dev swap of a template with an await (AW3)" (a separate engine for the test with `HostOf`, a fake `startAwait`: a swap that adds a section keeps the await's key hole and start box; a swap whose await is not in the running build fails, and nothing leaks); a `markup.zig` unit test of the op 17 mapping. Engine tests 99 of 99. Gates on 1136c68 + AW3 + AW3b: desktop-host pass 179 s, desktop-test-2 pass 215 s, engine tests 99/99; the specs_app markup.zig build exit 0. Engine hunk reviewed by the desktop session. Applied with git apply --index.

AW3: `{#await}` in boink (docs/BOINK_TASK_WRITES.md "AW3 result"). boink parses `{#await t}...{:then v}...{:catch e}...{/await}`, the short form `{#await t then v}` and `key={e}`, with 9 new error goldens (`AWAIT`, `AWAIT TASK`, `AWAIT COMPONENT`, `NAME CLASH`, `EACH SOURCE`; `AWAIT TARGET` on DVUI). It emits the `View` node `Await` (as `View.await`) and op 17 in the op list; each part is a function of its value with its own tables, nested awaits take the outer values, and the default key is `Str.inspect` of the field names the task reads (its read set). `ops` now takes a second argument, the platform's settle of a part `View`: `ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)`; every app's `ops` annotation changes (template apps, `examples/derived.roc`, `examples/macos/counter`, the desktop sets tests, the `tests/boink` apps). New in core: `Template.settled_await` and `settled_await_checked`; the web and desktop ops flavors settle through them, macOS settles nothing. `boink explain` gives the read set of each await's key and marks the holes and handlers of a settled part as all (the platform lowers a part from its view at the settle). LSP: completion of `#await`, `:then`, `:catch` and the close, hover of part values; tree-sitter grammar and highlights. New example `examples/search_tpl` (search with error and retry) and `tests/e2e/search_tpl_test.roc` (part 2, `e2e-templates`): a new key cancels the old task, the settle calls only the part's 2 holes, the `{:catch}` part, retry, the short form, the render law after every update. 6 mutants killed. Every size equals the record (template apps +0 B). The `devSwap` hunk for op 17 is not applied (`.tmp/aw3/devswap.patch`); until it lands, a dev swap of a template with an await in its root list is a build. Gates on 1136c68 + AW3: boink-test, e2e-templates 23/23, sizes (every size equals the record; perf/sizes.tsv untouched); on a29219c + AW3: boink-lsp-test, e2e-web-1/2, parts check, test, desktop-host, dvui-tpl. 6 mutants killed. Applied with git apply --index.

### Y0e: lifted closures capture the zoom fields they call (docs/BOINK_TASK_WRITES.md "Y0e result")

- Core (`Lift`): the closures that `lift_text`, `lift_keys`, `lift_diff`, `lift_fn` and a lifted `remove_if` make capture the zoom's `get`, `over` and `step`, read when the view is lifted, not the zoom. When `lift` runs at run time (an `each` in a `switch` branch), the compiler's call-pattern specialization cloned each closure that captured the known zoom record, and the clone and the original were two identical members of one lambda set. No API change.
- Size (`--opt=size`): `jsbench` -1,912 B, `todomvc` -1,798, `stress` -2,959, `widgets` -2,852, `shared` -196; `counter` and the template apps unchanged. Duplicate lambda-set members: `todomvc` 11 to 7, `stress` 12 to 10, `jsbench` 2 to 0.

### AW2c: settled await parts kept by shape (docs/BOINK_TASK_WRITES.md "AW2c result")

- Engine (`hostlib/engine`): a settle whose table has the shape of a part compiled before (the same op codes and static texts, K2's `sameShape`) uses that part's template and compiles nothing. The entry's key is a hash of the shape. A settled block keeps its own table (new block kind `settled`, the table in its `key`), its reader ops call that table, and its free drops it; the entry keeps a reference to the table it was compiled from and lives as a switch branch does. A part with a handler, list, switch, subscription, derive or nested await still compiles per settle. `lawPage` renders op 0 of each block's own table. `partEntry` is shared with the derive child.
- Tests: two new engine tests (`engine_await_test.zig`: the same shape compiles 0 times, a new shape or another static text once, two `each` items share one entry with their own tables); `examples/settles.roc` gets an `en` button and `tests/e2e/settles_test.roc` checks that `#lang` back to "en" and then "fr" compiles 0 times (5 compiles over the test before, 3 now). 6 mutants killed.
- Size: the release web host object's engine code +716 B (`settle` +554); an app with no await links about +160 B of it.

### V3c and V4: the calculator's hole calls in a gate, and the docs of V1 to V3 (docs/BOINK_RUN_WRITES.md 17)

- New test `tests/e2e/calc_tpl_test.roc` (e2e-web part 2; `scripts/boink-e2e.sh` builds `calc_tpl.wasm` and runs it in e2e-templates). It sends 14 keys to the root of `examples/calc_tpl` as keydown events alone and compares the hole calls of each update with a fixed expectation: digit 2, `+` 6, `=` 11, `/` 6, `=` by zero 2, Backspace 1, Escape 8, `m` 1, Shift 0, ArrowLeft 0, Enter 13 (with the static set: 11 to 15). It also checks the display, the error, the history count and the `M` mark, and the render law.
- `examples/calc_tpl/Calc.boink`: the header comment pointed to the `if` chain of V3cp (BOINK_RUN_WRITES 13). Now it says that each `match` branch that writes is an arm (R1, V2) and names the test. `app.roc` names the test too. No code change.
- Mutants (capped): the `m` branch also writes `error` (`m 2`, no visible change) and the default branch writes the model (every key takes the static set): `calc_tpl_test` fails on the counts.
- Docs (V4): BOINK_RUN_WRITES 3.4 as built (each never-wrong rule with the test or mutant that checks it), 3.2 points to the built form, 8 (every V row done with its commit; rows V3c and V3d), 10 (copied into BOINK_CONSOLIDATE; all done), section 2 pinned to `2ac0ad4` with three line numbers fixed (`parseStmt` `:788`, `DEPS` `:1351`, `Bench.boink:84-97`), 16.3 (the approved budget), new section 17 (V3c result); TEMPLATES_DESIGN 4.5 (the two act tables, the `arm k` and `rest` rows, 2f in the V3 template) and 5.11 (22 template e2e tests); BOINK_COMPARISONS 2.1 "Write precision" (built: template TodoMVC 0/12/0/9/11/7 against its L3 twin 6/12/10/9/9/7; calculator counts) and 2.9 row 1 status; BOINK_CONSOLIDATE V3c, V4 and 9b done.
- Sizes: none changed (calc_tpl is not in `perf/sizes.tsv`; only comments changed).
- Gates: e2e-templates (22 of 22), e2e-web-2.

### V3d: the desktop template TodoMVC in V3's form

- `examples/desktop/todomvc_tpl/TodoMvc.boink` takes V3's 2f statement-form keydowns and is again byte-identical to the web template; its `app.roc` comment says so. Desktop sets hole calls with sets 520 to 306 (863 without sets); the DOM after each of the 39 steps is unchanged, and the alloc limits pass. Gates: desktop-host, desktop-test-2, desktop-test-3, `boink check`.

### AW2: await blocks in the engine and the web, desktop and DVUI hosts (docs/BOINK_TASK_WRITES.md "AW2 result")

- Engine (`hostlib/engine`): op 17 (`AWAIT`) is a slot: its key hole, its pending part, its start box. A new key frees the part, mounts the pending part and starts the task with the pending block as its owner (optional hook `H.startAwait`), with the empty write set. `settle(block, table)`: for the live pending part of an await, the table is compiled as an entry of the slot (from op 1), the pending block is freed (which cancels the settling task, R7) and the part mounts in its place; only its holes are called. Else the table is dropped and the check host reports a broken promise. `lawPage`: the render law of a page with settled awaits (each marked await part replaced by the render of its table's op 0). Await parts never revive. New `engine_await_test.zig`.
- Web host: `roc_settle` defined; the task of an await is owned by its pending block and is no child of the running task; the check flavor's static render goes through `lawPage`; `stat_all(4 + k)` gives the await counts (check flavor). The glue is made again (no gate pair; keep results read by `payload_ok`/`payload_err`).
- Desktop and DVUI: `roc_settle` (`tasks::settle_await`, `tasks.settleAwait`: a canceled task's table is dropped; the engine runs on the main stack), `startAwait` sets the act to the pending block, the render law uses `lawPage`, a start in record mode keeps its act (an await mounted before `sim` is owned by its pending block). Both platforms lower with the new `Template.lower_await_checked` and render in law mode. Glues made again. `zig/boink/src/flavor.zig`'s desktop anchor and `tests/boink/flavor/desktop/` take the new `view_for_host` line.
- `scripts/hosted-check.py`: a host must define every hosted function of its platform's `main.roc`; run by `scripts/e2e-web.sh`, `scripts/desktop.sh host` and `zig build dvui-test-engine`.
- Tests: `examples/settles.roc` with `tests/e2e/settles_test.roc` (part 1): 3 keys give 2 cancels and 1 settle (1 compile, 2 hole calls), the `io.run!` child canceled, a nested await, awaits under `focus` and in `each` items, a hidden await never settles, law ok. `tests/dvui/apps/awaits.roc` (`dvui-test-sched`) and its desktop port (`scripts/desktop.sh sched awaits`, parity). `tests/e2e/await_swap_test.roc`: `accept_stale` is now caught by the modeled stale guard (1). 11 mutants killed, 1 equivalent.
- Sizes (`scripts/perf-record.sh sizes`): every web app +731 to +874 B (the engine; the release host object's code +1,605 B). Over budget: `counter` (73,476 B, budget 73,216), `jsbench` (97,567 / 97,472), `shared` (100,027 / 99,968), `outer_tpl` (72,289 / 72,256), `jsbench_tpl` (84,490 / 84,480), `todomvc_tpl` (102,089 / 101,376). Budgets not changed: the user decides.

### AW1: await blocks in core and the web platform (docs/BOINK_TASK_WRITES.md 4.3, "AW1 result")

- Core `View`: new variant `Await(key, pending, start)` (carrier C5, a variant separate from `Derive`, AW0c decision (a)); `View.await(key, task!, pending, then, catch)`: the pending part shows while the task runs with the key it started with; its end swaps in `then(v)` or `catch(e)` (nothing for `Canceled`); a new key cancels the task and shows the pending part again. The task gets `io.effects()` (`Io({})`: it reads `{}` and writes nothing). `View.render_in(view, model, env, law)`; `View.render` shows the pending part.
- `Lift`: the `Await` arm. `Template`: op 17 (key hole, start box, pending child), `lower_await(view, ctx, settle!, roots)` and `settled(part, ctx, roots)`; `lower` and `lower_checked` keep their signatures, and `Template` its fields.
- `Html.await` (BOINK_TASK_WRITES 4.4).
- Web platform: `Host.settle! : U32, Box(Template(a)) => {}` (`roc_settle`) declared; the host defines it in AW2. `view_for_host` lowers with `Template.lower_await`; `Law.settle_roots` gives a settled table its op 0 (the check flavor's law render; `Text("")` in release, whose `Law` package now depends on `core`). `zig/boink/src/flavor.zig`: the `ops` flavor edit finds the new `view_for_host` line.
- `Await.scripted` also answers the `Io` of a task that runs on it (kind 100 + k, packed as `Io.of_task` reads it).
- `TestHost`: an await mounts its pending part; `TestHost.settle!(h, n, aw, next!)` runs await `n`'s task with `aw` and gives `next!` the host with the settled part (continuation passing); `TestHost.awaits`; `lawful` checks each settled part against its own static render (Q5).
- Tests: `tests/e2e/await_block_test.roc` (L3, 14 steps, the render law at each: settle, a part that reads the model, a handler with the value, a new key, the catch part, a canceled task, under `focus`, in `each` items) and `tests/e2e/await_swap_test.roc` (the 12-step swap test on the op list: law failures 0; mutants `no_swap` 10 and `stale` 3 caught, `accept_stale` 0, guarded only by AW2's cancel), both in e2e part 1. Two `TestHost` mutants killed.
- Allocations: the check flavor's `Law.settle_roots` boxes the law render of a settled part, so its text hole captures only the box. Unboxed, that closure captured a `View` and joined every text hole's lambda set, and the updates that lower a part at run time allocated more in apps with no await: `todomvc.add` 20 calls (limit 18), `todomvc.toggle` 21 (19), `stress.inc` 140 (135). Now 18, 19 and 135, as on master; the limits are not changed (BOINK_TASK_WRITES AW1.4).
- `tests/boink/flavor/web/main.roc` and its `ops` diffs take the new `view_for_host` line.
- Sizes (`scripts/perf-record.sh sizes`, no `--update`, on `5940965`): `counter` +238 B, `jsbench` +356, `todomvc` +1,347, `stress` +1,367, `shared` +348, `widgets` +513; the template apps and `runtime.js` +0. `todomvc` is over its budget (120,409 B against 120,256, by 153 B): AW0c's measured C5 growth. Budgets raised under the user's AW1 decision (2026-11-27): `todomvc` 121,664 B and `stress` 149,632 B (measured + 1 %, rounded up to 64 B). First await (`aw_one` against `aw_base`): +21,308 B.

### V3: the template TodoMVC keydowns as statements (docs/BOINK_RUN_WRITES.md 16)

- `examples/todomvc_tpl/TodoMvc.boink`: the new-todo keydown is statements (`if e == "Enter" and !draft.trim().is_empty() { todos = ...; draft = ""; next_id = next_id + 1 }`) and the edit field keydown is `if e == "Enter" { todo = commit(todo) } else if e == "Escape" { todo.editing = Bool.False; todo.draft = todo.title }` (option 2f, BOINK_RUN_WRITES 12.7). The script functions `add_key` and `edit_key` are removed. Each act now has arms, so the merged edit field handler narrows; the Escape arm is one item update (2f) that writes `todos.editing todos.draft`.
- Hole calls on the check host (capped runs): key `a` 11 to 0, Enter (add) 15 to 12, edit key `x` 12 to 0, Escape 11 to 9, Enter (commit) 11, Enter on an empty draft (drop) 7; render law 14/0, no broken promises.
- New test `examples/todomvc/tests/key_calls_test.roc` (e2e-web part 1): sends each key as a keydown alone, checks the page after it, and compares the hole calls with `TODOMVC_KEY_CALLS` when set. `scripts/boink-e2e.sh` sets `TODOMVC_KEY_CALLS="a 0, Enter 12, x 0, Escape 9, commit 11, drop 7"` and no longer sets `TODOMVC_ADD_CALLS=15` (an add calls 12, the test's default). On the L3 app the test checks the behavior only (it calls 6, 12, 10, 9, 9, 7).
- Goldens: `tests/boink/todomvc` regenerated.
- Bytes: `web/size/todomvc_tpl.wasm` 100,680 to 101,339 B (+659 B). The 12.7 gates are met (rewrite +700 B, arms and engine +1,648 B, total +2,348 B), but the `perf/sizes.tsv` budget is 100,992 B: over by 347 B, so `perf/sizes.tsv` is not updated. The user decides on the budget.
- Mutants (capped): the template before V3 and the merged edit field handler with an arm-less act (`key_calls_test` fails on the counts), Enter that keeps the new-todo draft (`key_calls_test` and `add_test` fail). Escape without the draft reset is an equivalent mutant (the double-click sets the draft again).
- Not changed: boink. The desktop copy `examples/desktop/todomvc_tpl/TodoMvc.boink` follows in V3d.
- Gates: e2e-templates (21 of 21), e2e-web-1, e2e-web-2, l3-sets, parity-web, boink-test pass; sizes fails on the one budget above.

### V2 (boink 0.17.0): arm sets from boink, run reports on (docs/BOINK_RUN_WRITES.md 15)

- Run reports are on by default. The command flag `--arm-reports` is removed; `Options.arm_reports` stays for boink's own tests.
- Each arm of a handler (a run of writes in an `if` or `else` block, a `match` branch, a loop body) sets its bit in a mask, `var $boink_a = 1.U64` (bit 0: the act ran), with `$boink_a = $boink_a.bitwise_or(<2^(k+1)>)` as the first line of arm k. The act sends one `arm <mask>` report (kind 10), whatever arms ran; an arm in a loop sets its bit once.
- A pure act with arms returns `($boink_m, $boink_a)` (every act of the pure table then returns a pair, `($boink_m, 0)` with no arm), and the op's act (`boink_ab`) sends the report. The view's handler drops the mask, so `TestHost` and the flavors that lower the view run the act as before. An act with a `Ctx` sends the report at its end.
- An act with an edit report and no arm sends the base report (`arm 1`) first and its op gets `#b`: the engine (V1) trusts "no edit report" only after it.
- The op's `b`: the static set, then `#b<base>` and `#<mask>` for each arm (`"3 #b0 #1 #2"`). No reports in a component, a subscription, the view lowering (DVUI: no `#` tokens, and its host drops kind 10), an act whose set is all, or one with more than 58 arms.
- Not built as BOINK_RUN_WRITES 3.2 said: one act table with a `Ctx` for every act. `TestHost.fire_on` runs `Pure` handlers only, so every handler with an arm would vanish from `roc test` expects; and the `Ctx` maker and the kind 10 `say!` path would cost about 1,100 B more in calc_tpl. The mask in a `var` replaces one report line per arm (R1 made acts Roc blocks, so the variable needs no threading).
- 2f: writes to distinct fields of one `{#each}` item, one after the other (`todo.editing = Bool.False; todo.draft = todo.title`), are one item update: `boink_over_K($boink_m, env, d, |todo| { ..todo, editing: Bool.False, draft: todo.title })`. The write set stays the two fields. Only with nothing but white space between them, and a later write that reads the item only at a field no earlier write of the group wrote and no other template name.
- `boink explain`: `arm k  writes ...` and `rest  writes ...` (the base) for an act that reports, in place of R1's `run` rows. The hover of a handler shows its rest and the set of each arm; the hover of a write shows its arm.
- Bytes (release wasm, `--opt=size`, `release-ops`): calc_tpl +929 B with 11 report lines, the TodoMVC s2 form +657 B with 7, the TodoMVC template of master +698 B with 2. An arm line costs -25 to +18 B; the rest is a fixed part per module that reports (the pairs, the op's report, the mask's `to_str`). A module with no reporting act is unchanged. 2f: the TodoMVC s2 rewrite costs +700 B (+2,079 B without 2f). V3cp's 105 B per line was mostly the first report's fixed cost under the old design (BOINK_RUN_WRITES 15.3).
- Hole calls on the check host: calc_tpl keydown digit 2, `+` 6, `=` 11, `=` by zero 2, Backspace 1, Escape 8, `m` 1, Shift 0 (BOINK_RUN_WRITES 13.2); TodoMVC s2 key `a` 0, Enter 12, edit key `x` 0, Escape 9; render law 25/0 and 14/0.
- New golden `tests/boink/arms` (a `match`, an `if`/`else`, an arm in a loop, an arm that writes `model`, an effect, an edit with no arm, a fused item update; expects on the test host); every golden with a handler arm changes; boink unit tests for the mask, the pairs, the base report of an edit act, the explain rows and 2f; LSP hover cases for a handler's arm sets.
- Mutants (each capped): a dropped arm line (check host: render law 25/13, broken promises; unit test), no `#b` token (unit tests; the check host takes the static set: digit 11 calls, not 2), a wrong arm mask (check host: render law 25/15; unit test), the fused update writing one field (unit test; the arms golden's expect).
- Sizes (`scripts/perf-record.sh sizes`, all under budget, recorded in `perf/sizes.tsv` with `--update`): `web/size/jsbench_tpl.wasm` 83,636 to 83,740 B (+104 B, the base report of its edit acts), `web/size/todomvc_tpl.wasm` 99,982 to 100,680 B (+698 B, the drop keydown's arm; no call saved until V3), `web/speed/jsbench_tpl.wasm` 102,633 to 102,753 B (+120 B); the other sizes unchanged.
- Docs: BOINK_RUN_WRITES V2 row and the new section 15 (V2 result, the byte split by function); TEMPLATES_DESIGN 4.5 (arm sets, 2f), the per-run sets and the act lowering table of section 5, and 5.11; BOINK_CONSOLIDATE V2 and 9b.
- Gates: boink-test, boink-lsp-test, e2e-templates (20 of 20), e2e-web-1, e2e-web-2, l3-sets (the L3 `stress_test` leak check failed once and passed on the rerun; boink does not build that app), parity-web, dvui-tpl, desktop-host, desktop-test-2, desktop-test-3, sizes pass.

### The DVUI walk gate runs the cull and tween lines of the DVUI template apps

- `zig build dvui-test-walk -Ddvui`: new apps `tpl-window` (examples/dvui_tpl/window) and `tpl-fade` (examples/dvui_tpl/fade). Each app is built with `boink build`, as `dvui-tpl` builds it, at `--opt=speed` and `--opt=dev`. It is linked with the walk host (`libdvui-host-walk.a`) and runs its own script with `--boink-test`, with the Taffy layout and with `BOINK_LAYOUT=dvui` (8 runs, a time limit of 120 s each). `-Ddvui-only=tpl-window` or `-Ddvui-only=tpl-fade` runs one app.
- Thus the `dvui` lines of `window.txt` now run in a gate: `dvui expect culled #list 0 15`, `dvui expect walked_max #list 20`, `dvui scroll #list 2400` with `dvui expect calls 0`, and `shown` of rows 90, 0 and 199. Before this change, only a build by hand ran them (LW5). The `expect tween` and `expect leaving` lines of `fade.txt` run on DVUI's frames. No script line changed: the lines pass with the two layouts, and no line asserts the range of rows walked after the scroll (84 to 100 with Taffy, 85 to 101 with the DVUI layout).
- `zig build dvui-tpl` does not change: it runs the same scripts on the headless host, which skips the `dvui` lines.
- The DVUI host code (platforms/dvui/host) does not change.
- Wall time of `dvui-test-walk -Ddvui`, the whole step (110 runs, 8 of them new): 93 s to 97 s with a warm cache, 314 s from empty Zig caches (the boink and DVUI host builds included). Each is under the 600 s limit of one job. The step is not split.
- Mutants (each capped), each killed by `dvui-test-walk`: `dvui expect walked_max #list 5` in `window.txt` (FAIL line 13); `expect tween #box "alpha=0.4"` after 100 ms in `fade.txt` (FAIL line 12).
- Docs: docs/dvui/TESTING.md (the `dvui STEP` row; a new table of the walk gate's apps, how they are built and run); docs/dvui/TEMPLATES.md (the `dvui-test-walk` row, the fade example); docs/TEMPLATES_DESIGN.md 5.13 (the gate of the cull lines); the header comments of `window.txt` and `fade.txt`; the step list in scripts/ci.sh (`dvui-test-walk`; `dvui-tpl` now names fade and window).

### V1: run-time write sets, the engine (docs/BOINK_RUN_WRITES.md 3.3, 14)

- Engine (`hostlib/engine/compile.zig`): token 0 of a handler op's `b` stays the static write set; `#b<mask>` after it is the act's base set and each `#<mask>` an arm's set. `armTables` makes each handler's arm tables (per act: count, base, arms, each a set id) one record of `WIDS`, `Handler.arms`. A handler narrows only when each of its acts has a `#b` token. `record` now returns an equal record already kept, so a switch branch compiled again, an equal table and an arm mix that ran before add nothing.
- Engine (`engine.zig`): the `arm <mask>` report (`Ctx.edit!`, kind 10) sets the bits of the entries that ran (bit 0 the base). After each act, a missing base report, a bit past the act's table, a bad number or an unknown report word gives the event its static set and turns off the edit reports (the lists refresh in full: "no edit report" is trusted only after the base report); else `DEPS` and `WPATHS` are the join of the entries that ran (`joinArms`). A host that drops kind 10 (DVUI) and an op with no `#` token keep the static set, as before.
- No op has `#` tokens yet (boink emits them only with `--arm-reports` until V2), so hole calls are unchanged. With `boink gen --arm-reports`: TodoMVC with its keydowns as statements 0/12/0/9 (key `a`, Enter, edit key `x`, Escape; 8/12/12/11 without), the calc_tpl keydown `match` 2/6/11/2/1/8/1/0.
- Tests: `hostlib/engine/engine_arms_test.zig` and a compiler test in `compile_html_test.zig`; mutants killed: no base check, no table compare, edits trusted without the base report.
- Sizes: +991 B in every web app without an edit statement (`counter`, `outer_tpl`, `todomvc_tpl`), +1,103 to +1,116 B with one (`jsbench`, `stress`, `jsbench_tpl`; the `arm` word, +112 B), +1,226 B for `jsbench_tpl` at speed. Within BOINK_RUN_WRITES 12.5 option B (engine at most +1,000 B, `arm` word at most +200 B), and the 9 web budgets it put over (all but `widgets`) are raised under the user's V1 decision (2026-11-27; BOINK_RUN_WRITES 12.5 option B), measured + 1 % rounded up to 64 B; `sizes --update`.

### LW7: the contacts apps and the user guide of the windowed list (docs/TEMPLATES_DESIGN.md 5.13)

- New app `examples/contacts_tpl` (web): 10,000 contacts of 24 px in a 240 px box, `{#each contacts.keep_if(|c| matches(query, c)) as c (c.id) window={win}}`. A search field (`bind:value={query}`) writes the filter's field. A click on a row writes `sel`, an outer field that the rows read (`class:selected={c.id == sel}`). A detail pane shows the selected contact and renames it. Each row has a text field, so the focus pin is in use.
- New app `examples/macos/contacts_tpl` (macOS, the contacts app of the handover app table): the same model in a `list` with `Mac.list_window(30)`, a `text-field` search, a row `onselect` selection and a detail pane. `zig build boink-test` runs `boink check` (with `roc check`) on it. It does not run on Linux (no AppKit; T14).
- New test `tests/e2e/contacts_tpl_test.roc` (e2e part 2 and `scripts/l3-sets.sh`, the check host): 15 rows mounted at the start; a one-row scroll at the top, in the middle and in the filtered list calls 9 holes (the 4 plan holes and the 5 holes of the new row), and kept rows keep their nodes; a search keeps 1,000 of 10,000 contacts, the box height counts the kept contacts and every mounted row matches; a narrower search, no match (`{:else}`), all contacts again; the selection class moves; the rename shows in the row; the focused text field survives a scroll out above and below the window; the render law holds.
- Mutants (each capped) of `examples/contacts_tpl/Contacts.boink`, each killed by `contacts_tpl_test`: no `window={win}` (10,000 rows mounted), the search field without `bind:` (the search keeps all contacts), the filter without `query` (the box height stays 240,000 px).
- `examples/window_tpl` gets the `.gitignore` of its generated files, as the other template apps.
- Docs: README "Windowed lists" (the syntax, the window field, the rules, the target table, the errors, the `keep_if` cost, the examples); TEMPLATES_DESIGN 4.3 row and 5.13 (the apps table, the cost of a far jump); BOINK_MACOS_HANDOVER (the `keep_if` and app rows of the `.boink` form, the T16 row, the app table); TEMPLATE_TARGETS T13b row.
- Sizes: `scripts/perf-record.sh sizes --update` at HEAD 3b1d342 with this change: every size under its budget. One row changed: `web/size/widgets.wasm` 326,383 B to 324,315 B (-2,068 B; budget 328,768 B), from the LW1 to LW6 refactor of the window plan in `Lift`. The other 11 sizes and runtime.js equal the record. No release app uses the new apps.

### LW6: `keep_if` with `window=` (docs/TEMPLATES_DESIGN.md 5.13)

- boink gen: `{#each xs.keep_if(f) as x (x.id) window={win}}` lowers on every target. The `WINDOW` error "`keep_if` with `window=` comes in a later version" is removed. In window mode `lift` (html, macos) each plan hole binds the filter (`boink_keep`) and calls the kept helper of `Lift` with the filter after the list: `window_kept_top`, `window_kept_fill_keys` (html), `window_kept_keys`, `window_kept_bottom`. The plan holes read the filter's names, so a write of a field that the filter reads (`lo = lo + 1`) calls the keys and spacer holes. A row's env entry is its index in the source list (as `keep_if` without a window, 5.12): item writes, `drop(x)` and the pin (`focus_at`) use the source index. An index stays an `EACH` error. In window mode `host` (dvui) the each is the plain keyed each over the kept items. No target name in the lowering.
- `Lift` (packages/core): new `window_kept_keys`, `window_kept_fill_keys`, `window_kept_top`, `window_kept_bottom`: the plan of `each_window` over the kept items. The window counts kept items. Each helper makes one pass over the list (the kept count, the source indexes of the mounted kept places and the kept place of the focused row, in one fold). A filter change that leaves the window past the last kept item clamps the start to the kept length (no row mounted) until the box sends its clamped scroll offset (A5), as without a filter. The plan of `window_keys` and the other plain helpers is the same; it now shares `win_bounds`, `win_after` and `win_place_keys` with the kept plan.
- Cost (design risk R5): a scroll runs the filter once for each plan hole: 4 n calls on html (keys, fill keys, top, bottom), 3 n on macos. Native `--opt=speed`, the 4 html holes with a `contains` filter: 214 us for each scroll event at 10,000 rows, 1,067 us at 100,000 rows (2 to 4 us with no filter). The one-pass fallback of the design is not used.
- Tests: new golden `tests/boink/window_keep` (html; `Rows.boink`: a filter on `lo`, an item write, `drop`, `{:else}`; `Plain.boink`: the parity case) with TestHost expects: a filter change at the top, a scroll after a filter change, a filter change after a scroll (the clamp, then the clamped scroll event), the pinned row at its kept place and dropped by the filter, the item write and drop at the source index, no kept row, the render law; the render equal to `Html.each_window` over the filtered list on 10 models and after 5 scroll events; a one-row scroll calls 7 holes (as the L3 form), a scroll inside a row 4. `tests/boink/target_macos_window` gets `Keep.boink` (`--target=macos`) with expects (gaps in kept rows, the clamp, no `px`, parity with `Mac.each_window` over the filtered list); its `run.sh` checks both templates. `zig build macos-engine-test`: a new adapter test replays the op list of `Keep.roc` (a filter step, scrolls, the clamp; 6 records and 3 n filter calls for a one-row scroll); the boink fixture of the adapter test is now a function of the boink output. `roc test packages/core`: 2 new expects (the kept helpers equal the plain helpers over the filtered list on 7 windows; the pin at the kept place). A new gen unit test. `err_window_keep` is removed.
- Docs: TEMPLATES_DESIGN 4.3 row and 5.13 (the `keep_if` row, the cost row, the `WINDOW` row, the tests).
- Sizes (`scripts/perf-record.sh sizes`, no `--update`): every size under its budget. 11 of 12 sizes equal the record. `web/size/widgets.wasm` (it uses `Html.each_window`) is 324,315 B: 1,095 B less than with the LW1 to LW5 base (325,410 B), from the refactor of the plain window plan in `Lift` (`win_bounds`, `win_after`, `win_place_keys`); the record (326,383 B) differs already at the base (-973 B). No release app uses `keep_if` with `window=`; every other golden is byte-identical.

### LW5: the windowed list on the DVUI target (docs/TEMPLATES_DESIGN.md 5.13, docs/BOINK_SCHEMA.md 22)

- boink gen: `{#each xs as x (x.id) window={win}}` lowers on the dvui target (window mode `host`). The temporary `WINDOW TARGET` gate for mode `host` is removed. The lowering stays schema-driven: no target name in gen. In mode `host` the each is the plain keyed each of the same template without `window=` (a stored each). There are no spacers, no scroll handler and no pin handlers. The DVUI host culls the rows (platforms/dvui/host/cull.zig). The checks stay as in mode `lift`: `WINDOW` (a root field path; not in a component or a nested each; not with `select=` or `keep_if`), `WINDOW TYPE` (`Lift.Window`) and `WINDOW PLACE` (the parent is a `scroll`, `column` or `row`; the each is its only child). boink imports `core.Lift` for the window type, as in mode `lift`.
- Nothing writes the window field on DVUI (risk R3 of the design). It keeps its value from `init!`, and the engine mounts every row. `boink explain` gives the row `window  win: mode host, the dvui host culls the rows in <scroll>; nothing writes win  reads nothing`. The language server hover of `window=` says that the host culls the rows and that nothing writes the field.
- `WINDOW TARGET` now applies only to a schema with no `window` entry (a gen unit test; every boink target has an entry). The golden `err_window_target` becomes `err_window_dvui_place`: `--target=dvui` with the each in a `window` gives `WINDOW PLACE`.
- Tests: new golden `tests/boink/target_dvui_window` (`Rows.boink`: a windowed each of buttons in a `scroll`). Its `run.sh` compares `Rows.roc`, `.roc.map` and `Rows.explain.txt` for the platform line of platforms/dvui and for `--target=dvui`. It checks that the output equals the output of the same template with `window={win}` blanked out (apart from the source hash and the each's header comment), runs `boink check`, and runs `roc test` on the output (100 rows mounted, no spacer, no `px`, an item write, the window unchanged, the render law). A new gen unit test covers mode `host` (the plain each, the import, no `Lift.window_` helper, no handler, the explain row, the two `WINDOW PLACE` errors). The `lsp_analyze` window test gets the dvui hover.
- `zig build dvui-tpl`: new app examples/dvui_tpl/window (`Rows.boink`, 200 rows in a 400 px `scroll`, an add button with `onclick|shape`). Its script `window.txt` checks every row mounted, an item write (3 hole calls: the item's 2 holes and the title hole) and an append (4: title, keys, the new item's 2), and that the model keeps its window. The cull lines (`dvui expect culled #list 0 15`, `walked_max`, `shown` after `dvui scroll #list 2400`, 0 hole calls for the scroll) run in the DVUI walk only. They pass when the app is linked with the walk host (`libdvui-host-walk.a`), with both layouts (Taffy and `BOINK_LAYOUT=dvui`).
- No DVUI host code changed.
- Docs: TEMPLATES_DESIGN 4.3 row and 5.13 (a target table, the mode `host` row, the `WINDOW TARGET` row, the tests), docs/dvui/TEMPLATES.md (the `window=` row, the dvui-tpl row), BOINK_SCHEMA 22.6 (the dvui entry is read).
- Sizes: no release code changed. gen output for apps without `window=` is byte-identical (every other golden unchanged). The new DVUI example is not in perf/sizes.tsv.

### LW4: the windowed list on the macOS target (docs/TEMPLATES_DESIGN.md 5.13, docs/TEMPLATE_TARGETS.md C3)

- boink gen: `{#each xs as x (x.id) window={win}}` lowers on the macos target. The temporary `WINDOW TARGET` gate for macos is removed. The lowering stays schema-driven. The macos `window` entry gives the C3 table form of `Mac.each_window`: a top `list-gap`, the rows each (a switch of the item and a gap `list-gap`), and a bottom `list-gap`. Each gap has a `rows` hole (kind 11) with no unit. There are no fillers and no pin handlers. The scroll handler is on the `list` (mode 4, writes only the window path).
- `WINDOW TARGET` now applies only when the schema has no `window` entry or the entry has mode `host` (DVUI, step LW5). `err_window_target` checks `--target=dvui` only.
- Tests: new golden `tests/boink/target_macos_window` (`Rows.boink`: a `vstack` with an edit button and a `list` with the windowed each; `Rows.roc`, `.roc.map`, `Rows.explain.txt`; `run.sh` compares the output for `--target=macos` and for the platform line of platforms/macos, runs `boink check`, and runs `roc test` on the output of the boink under test). The expects use the values of the `Mac.each_window` expects: rows `r0` to `r5` with gaps `0 94`; after "20 3", rows `r18` to `r25` with gaps `18 74`; after "21 3", gaps `19 73`. They also check no `px`, an edit of the list, the empty list and the render law. The list renders the same as `Mac.each_window` on 6 models and after 4 scroll events.
- `zig build macos-engine-test`: 2 new tests in `platforms/macos/engine/adapter_test.zig` replay the op list of the golden's `Rows.roc` on the adapter. The op list is read at compile time from `boink_spec_<n>` and `boink_branch`. The holes and handlers run by their roles (the comments of `boink_texts`, `boink_keys`, `boink_acts`) over the Lift plan. The tests cover the T13b steps: 100 rows (the gap strings of the Mac.roc expects, a one-row scroll of 6 records, an edit) and 100,000 rows (4 scrolls, insert and remove above and in the window, a filter, a scroll after it). After each step, the replay equals the reference. The table read from the records has the list length, the start index, the row count and each mounted row at its index, with 0 `px` values, 0 STYLE records, 2 gaps and 1 list slot (no filler each). `build.zig` gives the test the golden as the anonymous import `target_macos_window`.
- Docs: TEMPLATE_TARGETS C3 and T13b rows, BOINK_MACOS_HANDOVER 1.3 and 1.7 (the `.boink` form), TEMPLATES_DESIGN 4.3 row and 5.13 (the macos target, the `WINDOW TARGET` row, the tests), BOINK_SCHEMA 22 (the macos entry is read).
- Sizes: no release code changed (gen output for apps without `window=` is byte-identical; the adapter code did not change).

### LW3: the windowed list in a template, `{#each xs as x (x.id) window={win}}` (docs/TEMPLATES_DESIGN.md 5.13)

- boink parser: the options after the key of `{#each}` are in any order, each at most once: `select={path}`, `window={path}`. `window={}`, an unclosed brace and a second option are `EACH` errors.
- boink gen (html, window mode `lift`): the parts of `Lift.each_window` from the schema's `window` entry (docs/BOINK_SCHEMA.md 22.6), on the LW1 helpers of `Lift`: a top spacer (`window_top`), fillers (`window_fill_keys`, when `fill`), the rows (an each over `window_keys`, indexed keys, of a switch: the item or a gap spacer, `window_is_gap`, `window_gap`), a bottom spacer (`window_bottom`), then the `{:else}`. The scroll handler (`Lift.window_scrolled`) goes on the scroll box (the parent, or the first element around it not in `through`: a `tbody` or `table` gives it to the `div` around the table); the pin handlers (`window_pinned`, `window_unpinned`) go on the item's root element. Every window handler has mode 4 and writes only the window path. The index is the index in the list; outer fields give `EachBy(1, ...)`. A windowed each has no stored mark and no drop self. The window field is a key field (a root write of it calls the keys). No target name in the lowering.
- New boink errors: `WINDOW` (not a root field path; in a component or another `{#each}`; with `select=`; with `keep_if`, step LW6), `WINDOW TYPE` (a declared type not in `types`), `WINDOW TARGET` (no entry; mode `host`, DVUI, step LW5; macos, step LW4), `WINDOW PLACE` (not the only child of an element; a parent not in `parents`; no scroll box around a `through` parent), `WINDOW ITEM ROOT` (with `pin`, an item that is not one element).
- `boink explain`: a `window` row (the path, the scroll box, the spacer), the handlers `scroll, window`, `focusin, window pin`, `focusout, window unpin`, the holes `window top`, `window bottom`, `window gap`, `window place`, `window filler`, the keys `window keys`, `window fill`. Language server: the hover of `window=` (the entry's `doc` and types), the path's type and window rows.
- tree-sitter grammar: `window={...}` in the `{#each}` header (field `window`), `window` highlighted as a keyword (and in the Zed copy); a corpus case.
- Tests: goldens `tests/boink/window` (`Rows.boink`: index, item write, `drop`, outer field, `{:else}`; `Plain.boink`: render equal to `Html.each_window` on 6 models; a one-row scroll calls 7 holes, as `Html.each_window`) and `tests/boink/window_table` (`div > table > tbody`, `ui.win`, `tr` spacers, the handler on the `div`, render equal to `Html.window_rows`), with TestHost expects and the render law; `err_window_option`, `_empty`, `_path`, `_type`, `_place`, `_box`, `_nested`, `_component`, `_select`, `_keep`, `_item_root`, `_clash`, and `err_window_target` (`--target=dvui`, `--target=macos`). Unit tests: the lowering from a macOS-like test entry (no `px`, no fillers, no pin), the parent rule, no entry; the language server hover and completion. New example `examples/window_tpl` (100,000 rows) with `tests/e2e/window_tpl_test.roc` (part 2, and `scripts/l3-sets.sh`): a one-row scroll calls 11 holes at the top and in the middle of the list (2 keys, 2 spacers, the status hole, the 6 holes of the new row), kept rows keep their nodes, the focused text field survives a scroll out above and below, the render law holds.
- Sizes: no release app uses the form, and every other `.boink` output is byte-identical; no runtime code changed in LW3.

### LW1: the window plan of `Lift.each_window` as exported helpers (docs/TEMPLATE_TARGETS.md T4w)

- `packages/core/Lift.roc`: new exported helpers, one for each part of the window plan: `Lift.window_keys` (the indexed keys of the mounted places, gaps included), `Lift.window_fill_keys` (the filler keys after the top spacer), `Lift.window_top` and `Lift.window_bottom` (the spacer sizes, rows times `row`, with no unit), `Lift.window_is_gap` and `Lift.window_gap` (a gap place and its size, from the env), `Lift.window_scrolled` (the window after the scroll data "TOP HEIGHT"), `Lift.window_pinned` and `Lift.window_unpinned` (the focus pin).
- `Lift.each_window` and `Lift.window_scroll` now use these helpers. So the L3 form and the code that boink will generate for a windowed each (step W3 of the windowed-list design) have one plan. The plan arithmetic did not change.
- The output of every user of `Lift.each_window` did not change: `Html.each_window`, `Html.window_rows` (and `Ui` tables), `Mac.each_window`, and the desktop biglist and table apps. Their existing expects and scripts pass with no change.
- One difference: a scroll event whose data does not parse now writes an equal window through the lens. Before, the handler returned the model and did not write. The hosts always send "TOP HEIGHT", so no app sees this.
- Tests: 5 new expects in `Lift.roc` (the keys and the spacer sizes with overscan and at the end of the list; a row pinned above and below the window, and a focus key that is not at its index; the fillers for stripe 2 and 6; the gap test at its bound; the scroll data and the unpin index).
- Mutants (each capped): `window_top` one row too large; `window_top` without the pin; `window_unpinned` without the index check; `window_is_gap` with `>` in place of `>=`. Each one fails at least one expect.
- Docs: TEMPLATE_TARGETS T4w.

LW2: boink schema field `window` (the windowed list, step W2 of the design). `schema.zig` gets `Window` (`mode` lift or host, `spacers`, `suffix`, `fill`, `scroll`, `pin`, `parents`, `through`, `types`, `doc`), `Spacer` (an entry with a `parent` wins over the entry with no parent: `spacerOf`), `Static`, `Pin` and `Schema.window` (optional). The entry is the frontend's own: an included schema cannot set it. `windowError` checks the entry at compile time in `resolve` (22.3 of docs/BOINK_SCHEMA.md). Entries: html (`lift`, `div` spacer, `tr` in `tbody` and `table`, hole 14 `height`, `px`, fillers, pin `focusin` and `focusout`, through `tbody` and `table`), macos (`lift`, `list-gap` hole 11 `rows`, no px, no fillers, no pin, parent `list`), dvui (`host`, parents `scroll`, `column`, `row`; DVUI host code unchanged). Nothing reads the entry yet (LW3). Unit tests: the entries, and each bad-entry check. Gates: zig/boink test (77 of 77), boink-test, boink-lsp-test pass with no golden change. 5 mutants killed (4 by unit tests, 1 by a compile error). No release code changed, so sizes are unchanged. docs/BOINK_SCHEMA.md section 22.

### X2: `ctx.at` gives a template task its writers (docs/BOINK_TASK_WRITES.md "X2 result", docs/TEMPLATES_DESIGN.md 4.8)

- boink: `ctx.at(paths).run!(|io, w| t)` and `.latest!(key, |io, w| t)` in an element handler or a `<boink:effect>` handler. Paths (`hits`, `feed.items`), `name: path`, groups `name: (a, b)` (one write, one refresh), the root writer `model`; in an `{#each}`, paths of the innermost item. The task gets `io : Io({})` and its writers (`Writer(T)`; one unnamed path gives the writer itself).
- Generated code: one wrapper `boink_at_N` per call (`Io.effects` and `Writer.of(boink_io, k, Lens.new(...))`, in-place lenses, `boink_over_<field>` for a root field); the statement becomes `boink_ctx.run!(boink_at_N(t))`. Writer tokens `>/hits`, `>/busy+/error`, `>/` (root paths) after a handler's labels in `a`, with its own write labels in `a` too, or leading a task node's `b`; both the op list and the DVUI view.
- `<boink:effect>` replaces `<boink:task>` (no alias; the op is still `Sub("task", ...)`). Schema `Sub.tag`; the language server completes `boink:effect`.
- The switch op of a keyed task node has its key hole's read set in `b` (was all).
- New boink errors `PLACE`: overlapping paths in a group, two group paths with one last name, two writers with one name or a writer named `io`, not a path or place, a path outside the item in an `{#each}`, no `.run!`/`.latest!`, another task or reply through `ctx` in a handler with `ctx.at`, two handlers of one event with writers. `boink explain` has a `writer` row per writer.
- Tests: golden `tests/boink/writers` (output, map, explain, `roc check`, `roc test`), `err_place_overlap`, `err_place_name`, `err_place_item`, `err_place_ctx`; `m3` moved to `<boink:effect>` (hash, comment columns, the key hole set `b: "8"`); `body_forms` gets its `Forms.roc` and map (ignored by a tracked `.gitignore` since R1, so the golden failed in a fresh checkout). New example `examples/writers_tpl` and `tests/e2e/writers_tpl_test.roc` (part 1, and `scripts/boink-e2e.sh`): calls 0, 1, 2, 1, 7 and a keyed node's write 1. `tests/lsp/client.py` and the schema unit tests use `boink:effect`. Mutants: two type mutants (a write through `io`, a missing writer) fail `roc check`; four token-emission mutants fail `writers_tpl_test`.
- Gates: boink-test, boink-lsp-test, e2e-templates 20/20, e2e-web-1 30/30, l3-sets 21/21, dvui-tpl. Every other `.boink` output is byte-identical, so desktop gates were not run. `stress_tpl` hole calls 6,571 -> 3,948 before and after. Sizes: every size equals the record.

### C4h: the rules app's task writes in label scopes (docs/BOINK_CONSOLIDATE.md C4h, 9.14)

- Finding: the 9.14 cause was wrong. A task node mounted at init (the `watch` task, a `when!`) already writes its label scope on DVUI, web and desktop: its starter runs through `fire`, so its tasks keep the node's `Sub.deps` (its scope or writer list). No host or engine change.
- The 7 calls came from the tasks of handlers at the root. A handler's tasks keep the label scope around the handler (`Handler.reply`, docs/BOINK_WRITES.md 3.5), not its own `.writes`. `tests/dvui/apps/rules.roc`: the restart, relay, spawn, flag, busy and compute buttons are each in a `Dvui.scope` of what they and their tasks write, with no `.writes`. The comment there now says so.
- Hole calls (`tests/dvui/sched/rules.expected`): relay 7 to 1, spawn 7 to 1, flag 7 to 1, busy 7 to 2 (twice), compute 7 to 1; the script's sum 169 to 133. The task trace is equal. Mutants: dropping the flag scope fails the golden (flag 7); dropping the scope around `watch` gives press 3 7 calls, not 1.
- Sizes: no host, engine or web file changed.
- Desktop: `tests/desktop/sched/apps/rules.roc`, the html copy, had no labels. It now has the DVUI app's whole label set (`Html.scope` and `.writes`, the same paths), so the copies stay alike. Hole calls of the script (seed 0, `BOINK_SCRIPT_CALLS=1`) go from 902 to 139. `tests/desktop/sched/rules.expected` is unchanged: the desktop counts ops per step, and the scopes add none.

### X2b: the writers of a task, a write set per write (docs/BOINK_TASK_WRITES.md 3.3, X2b)

- Core: `Writer(a)` (`packages/core/Writer.roc`), a writer of one place of a task: `Writer.of(io, k, lens)`, `write!`, `defer!`, `read!`, `when!`, over one stored function (`Io.writer_access`). `Io.effects : Io(s) -> Io({})`, the effects of a task with writers: it reads `{}`, drops writes with no host call, and gives its children effects too. A write through writer `k` carries the tag `k + 1` in the mode bits from 8 up.
- Engine (`hostlib/engine/compile.zig`): writer tokens `>path`, `>a+b` (a group: one write, one refresh) and `>/` (the root) among a handler's labels (those of the first act of its event) or leading a task node's `b`, before its name and key. Each token is one write set made when the template compiles; the list is a record of `WIDS` and its value is the handler's `reply` or the node's `deps`. A handler or node with writer tokens gives its tasks the empty own set: its start, the task's end reply and a write with no writer wake nothing. `Compiler.writerSet(w, tag)` gives the set of one write; `labelsSet` skips writer tokens.
- Hosts: the web `roc_access`, the DVUI and desktop `Host.write!` split the mode from the tag and give each write, and each defer, its writer's set (desktop export `boink_engine_writer_set`; a scheduler `Defer` keeps its `writes`). The DVUI and desktop platforms' `access!` pass a tagged write on (`mode & 255 < 2`). On the web a task started while a task runs (a child, a spawn) keeps that task's set; it kept `ACT_DEPS` (all) before, as the desktop and DVUI hosts did not.
- Tests: `hostlib/engine/engine_writers_test.zig` (a `busy` write calls no `hits` hole; a group write is one refresh of both; `>/` all; no call for the own set) and a compiler test in `compile_html_test.zig`; `examples/writers.roc` with `tests/e2e/writers_test.roc` (part 1): hole calls 0 at the click, 1 for `busy`, 2 for the group, 1 for a child's `hits`, 5 for the root, then the `busy` defer; `tests/dvui/apps/writers.roc` with `tests/dvui/sched/writers.txt` and the desktop port `tests/desktop/sched/apps/writers.roc` (seeds 0 to 20, the golden equal to the DVUI one). Mutants killed: the group split, writer labels in the handler's own set, a list that is not the empty set, a handler or task node that ignores its tokens, a task node that reads tokens past its lead, an index off by one, tag 0 keeping the list, a subscription other than a task node, and on the hosts a tag ignored (web, DVUI, desktop) and a web child with all.
- Sizes: +529 to +561 B per web app, all host code (`writersOf` +360, `node` +194, `record` +89 with `newSet` -84, `roc_access` +86, `maskOf` +31, `eReply` +12), within every budget; the Roc side adds nothing to an app with no writer. No budget changed; `perf/sizes.tsv` updated (`sizes --update`).

### X0, X1: `View.effect` and `Html.effect`, a keyed task node with one template (docs/BOINK_CONSOLIDATE.md 4.2, X0, X1)

- `View.effect : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)`: a `Switch` of kind 2 over one task node (`Sub("task", " ", ...)`). The host keeps one template for every key and remounts it when the key changes (the old task is canceled, the new one starts); the act reads the key from the model at mount. `Html.effect` and `Dvui.effect` call it. `View.load` is built on it.
- Removed with no alias: `View.task_of`, `Html.task_of`, `Dvui.task_of`. Callers moved: the 6 desktop sched apps (`checks`, `dashboard`, `lists`, `mirrors`, `notes`; `search` through `Html.load`), `examples/dvui/{checks,dashboard,mirrors,notes,tailwind/todos}.roc`, `tests/dvui/apps/lists.roc`, the core and html expects, the docs (README, `hostlib/engine/README.md`, `docs/dvui/` CONCEPTS, COOKBOOK, TROUBLESHOOTING).
- Label scope (the C4b finding): a task node in a switch branch wrote all, because a branch compiles alone at the root. A switch of `n` 2 keeps the write set of the label scope around it in its slot (`keys_deps`), and the engine compiles its branch with that set in `Compiler.BRANCH_REPLY`, which a task node at the branch root takes (`hostlib/engine/compile.zig`, `engine.zig`). Kinds 0 and 1 (`switch`, `remount`, boink's `{#key}` and `<boink:task key>`) are unchanged.
- Hole calls: DVUI search typing 5 to 3 per key (`tests/dvui/sched/search.expected`, `examples/dvui/search.test.expected`), lists query 6 to 2, checks blur 1 to 0; one tree op fewer per new key. Desktop sched goldens follow the DVUI ones (seeds 0 to 20; `SCHED_CALLS` ticker 202).
- Visible changes: a task started by an effect is named `[task]` in traces (it was named by its key), and the hosts' `expect tasks`/`task_log` show `" "` for it. `TestHost.tasks()` still lists an effect as `" key"`.
- Tests: `examples/effect.roc` and `tests/e2e/effect_test.roc` (part 1): the key changes 3 times, giving 3 starts with the key of each mount, 2 cancels and 1 compile (`stat_compiles`). On the old `task_of` it failed with `Compiles(3)`. A compiler unit test in `compile_html_test.zig` covers a task node in a branch of `n` 0, 1 and 2 under a scope, and of `n` 2 at the root.
- Sizes: +113 B in every web app (`counter` 70,849 to 70,962 B; `widgets` +115 B; `jsbench_tpl` at speed +115 B), all engine code (the slot set and `BRANCH_REPLY`). That is over the X1 row's "others equal"; it was kept by the manager's decision (2026-11-27) for the drops in hole calls. Every app stays within its budget, and `perf/sizes.tsv` is updated with no budget changed (BM1r). The Roc side costs nothing in an app without `effect`. runtime.js is unchanged.
- The slot field `keys_deps` has a second meaning in a switch slot (the scope's write set), stated where it is declared.

### E8e: FLIP on DVUI, `Dvui.animate_items` (docs/BOINK_CONSOLIDATE.md E8e; E8 complete)

- Engine adapter (`engine/engine.zig`): the shared engine's optional hook `flip(anchor)` goes to the tree, so a refresh of a keyed each whose item template has `data-boink-animate` (`ANIM_FLIP`) calls it before its first insert, removal or move.
- Tree (`tree.zig`): `Flags.flip` on nodes with a `data-boink-animate` attribute; `places` (where each such node was drawn in the last walk), `flip(anchor)` keeps the places of the marked siblings before the anchor (the first record since the last walk counts), `flipTo(h, new)` starts the play when the next walk places the node, `placed(h, at)`.
- Player (`tween.zig`): `Player.flip(node, gen, si, old, new)`: a play of the `data-boink-animate` spec (`Tween.flip`: `0%{mx:1;my:1}`) with the delta `old - new`, from the clock of the walk that draws its first frame; the old place includes a running FLIP's offset, so a move during the play starts from where the item is drawn. No move, or reduced motion without `always`: no play. One play per node: a node that plays its intro or outro does not FLIP.
- Draw (`widgets3.TweenBox`, `walk.zig`): the box of a `Flags.flip` node gives the tree its new place before the offset and writes the place it is drawn at; a FLIP started in a walk counts as running and asks for the next frame (idle stays 0 frames). The walk clears `places` before it and the kept places after it.
- A leaving item stays in the flow (DVUI has no absolute place; design risk R5): it fades out in place, and the items after it move up at once when its outro ends (docs/dvui/TEMPLATES.md). The web takes it out of the flow at its place.
- `Dvui.roc`: `Dvui.animate_items : Tween -> Prop(s, w)` (`Dvui.animate` is the enter widget), with an expect of its rendered attribute.
- Script language: `dvui STEP` runs STEP under DVUI only; headless prints `skip N:` (the headless host has no layout, so no FLIP plays there). docs/dvui/TESTING.md.
- Tests: `tests/dvui/apps/tween_flip.roc` with `tests/dvui/scripts/tween_flip.txt` in `dvui-test-engine` (the list, no play) and `dvui-test-walk` (both layouts): a reverse of 2 items 20 px high, `dy=-20` at 0 ms, `-10` at 100 ms, `0` at 200 ms; a reverse in flight from 10 px goes `-10`, `-5`, `0`; reduced motion; a leaving item in the flow. Unit tests in `tween.zig` and `tree.zig`. Mutants killed (each in a 600 s scope): the delta sign, no `flip` hook in the adapter, no places written, the play's start held to the next tick.
- Gates: `dvui-check`, `dvui-test-engine`, `dvui-test-sched`, `dvui-test-walk` (25 apps, `tween_flip` added; walk ratio 1.09 to 1.10, gate 1.2), `dvui-tpl`, `dvui-release` pass.
- Sizes: web unchanged (no web code changed). A DVUI app with no animation (`todos`): the same section sizes and byte-identical `.text`. DVUI headless host (`dvui-release`) text 2,242,975 to 2,247,330 B (+4,355 B), file 3,629,528 to 3,635,136 B (+5,608 B).

### K2: `View.computed` and `Html.computed`, the child form of a derived value (docs/BOINK_CONSOLIDATE.md K2, 11.8)

- `View.computed : (s -> k), (k -> View(s)) -> View(s) where [k.is_eq : k, k -> Bool]` and `Html.computed` (the same): the value is visible in the child only; the user declares no field and gives no lens. A new value that is equal to the old (`is_eq`) gives `[]`, so no hole of the child is called.
- Engine (`engine.zig`): op DERIVE with `n` 0 is a slot like any other (its child is the ops of its table after op 0), compiled once from the first table into a switch entry of the slot (`childTemplate`); its reader ops get the mark `CHILD_READER`, so a hole calls the same op of the current table (`childFn`). A new value with the same shape (`sameShape`) keeps the nodes and calls every hole of the child (`refreshEvery`); a new shape mounts the child again. Holes of the child that name no labels read `DERIVE_PLACE`, so a write that keeps the value calls none of them. Both derive forms step their table in one place (`nextTable`); `show`, `switch` and the child drop and mount their part through `dropPart` and `mountPart`. The check host verifies the child's derive (`verifyDerive`) and its block.
- `compile.zig`: the child form is no longer a malformed template; `IN_DERIVE` (a read outside any label scope is a read of `DERIVE_PLACE`); one `sameStr`.
- L3 TodoMVC's count (`left`) is `Html.computed`: hole calls 159 to 157 over the C0 steps (law `ok 16`); `tests/e2e/alloc_limits.txt` raised for the derive table (`todomvc.add` 5 to 18 allocations, `todomvc.toggle` 7 to 19).
- Tests: `examples/computed.roc` with `tests/e2e/computed_test.roc` (in `tests/e2e/parts.txt`); 2 engine unit tests in `engine_derive_test.zig` (compiled once, same shape keeps nodes, a new shape remounts; the check host's "derived" line); the mask test in `engine.zig` (the ops that keep the shape, the reader ops), 2 mutants killed.
- Size: +1,371 to +1,449 B per web app with no `computed` (all host engine code; the Roc side is unchanged in such an app), TodoMVC +2,890 B against the +2,900 B row gate. Size work (plain reductions only, user decision 2026-11-26): shared `nextTable` -216 B, `dropPart`/`mountPart` -103 B, bit masks -21 B, one `sameStr` -19 B. User decision (2026-11-27): the K2 sizes are accepted; 9 `perf/sizes.tsv` budgets raised.

### R1 (boink 0.16.0): a handler body is a Roc block (docs/BOINK_HANDLER_BODIES.md 3)

- A handler body is now a Roc block. Roc parses all of its control flow: `if`/`else if`/`else` (no `else` needed), `match` with guards and patterns, `for`, `while`, locals, `var`, `dbg`, `expect`, effect calls. boink does not parse them. It rewrites only the leaves, the forms that Roc does not have: a write `path = e`, `model = e`, `drop(x)`, `select`. Their syntax does not change.
- Lowering: the act is `var $boink_m = m`, the body copied line by line with each leaf replaced by a reassignment of `$boink_m`, then `$boink_m`. A template name in copied text reads the current model in place (`$boink_m.f`); the names on the right of a write that gives a closure to `boink_over_*` are read into fresh `boink_r` locals right before it, so the write stays in place. The handler's parameter is bound once (`e = ev`). The `if`/`boink_m1`/`boink_c`/`else m` threading is gone.
- Statement starts follow Roc: a new line starts a statement unless it starts with a binary operator, `.`, `->`, `|>`, `else`, `and`, `or` or a closer, or the line above ends with an operator. `;` still splits statements on one line (boink turns it into a new line). A record literal in an `if` condition needs no parentheses now: `if pos == { x: 0, y: 0 } { ... }`.
- New errors: `WRITE` (a write inside an expression, a lambda or an expression block), `MATCH BRANCH` (a `match` branch that writes needs braces; the message shows the rewrite), `RETURN` (`return` in a handler), and `NAME CLASH` for a Roc binder (a `match` pattern, a `for` pattern, a lambda parameter, a local in an expression block) that names a model field, a prop, a template name, the handler's parameter, `ctx` or a reserved name. Any other statement that is not Roc is now Roc's error at the user's text (before: boink's `STATEMENT`).
- An effect call (`name!`) anywhere in the body, also in one `match` branch or a loop, makes the handler a `Ctx` handler. An edit statement in a loop reports one edit for each iteration.
- Runs: a run is a maximal run of leaves in one statement group (V's arm, docs/BOINK_RUN_WRITES.md 3.1), found from the tokens for every construct. `boink explain` and the hover of the language server show a `write` row for each leaf of a body with more than one, and a `run` row (`arm k`) for each run of a nested group. V's run reports (`Ctx.edit!(boink_ctx, "arm", ...)`, the `#b` and `#` op tokens) are written only with `boink emit --arm-reports` / `gen --arm-reports` (`Options.arm_reports`): a host without the V1 engine drops the `arm` word and refreshes an edited list in full, so they stay off until V1.
- Bug: a handler whose `}` stood on a line of its own after its body (`onkeydown={|e|` ... `}>`) gave a stray static attribute named `}` on its element (`Static("}", "")`, an op `{ c: 10, a: "}" }`). The parser now skips the white space before the closing `}` of a braced attribute value.
- examples/calc_tpl: the keydown is one `match` on the key.
- Every golden with a handler changes its generated code (byte identity is not a goal). New goldens: `tests/boink/body_forms` (a multi-line `match` keydown with a guard, a binder, an effect in one branch; `for` with an edit; locals; continued lines; a record in an `if` condition; `;`; a `match` with a binder of a non-field name; expects on the test host), `err_binder_match`, `err_binder_for`, `err_binder_lambda`, `err_binder_param`, `err_write_lambda`, `err_write_expr`, `err_match_brace`, `err_return`; `err_stmt` now checks "Nothing after `=`". Unit tests: gen "handler bodies (R1)" (leaves, runs, arm reports; statement starts and the record rule). boink-lsp-test: hover on a write in a `match` branch and its run.
- Docs: TEMPLATES_DESIGN 4.5, 5.5, 5.8, 7; BOINK_RUN_WRITES 3.1 (an arm is a run); BOINK_CONSOLIDATE R1, R2; BOINK_HANDLER_BODIES 5 and the new 9 (R1 results). `boink emit` usage names `--arm-reports`.
- calc_tpl hole calls with `--arm-reports` on the check host with the E2b probe engine: digit 2, `+` 6, `=` 11, `=` by zero 2, Backspace 1, Escape 8, `m` 1, Shift 0 (the V3cp `if`-chain values, BOINK_RUN_WRITES 13.2); render law 25/0. Without reports: 11, 11, 13, 14, 14, 13, 13, 13.
- Mutants (each build capped): a dropped run report fails the check host (render law 25/13, broken promise); the `WRITE` check off fails `err_write_lambda` and `err_write_expr`; a `match` pattern name not bound fails `err_binder_match` (it reads the field `count`).
- Sizes: `web/size/todomvc_tpl.wasm` 97,048 to 96,954 B (-94 B: the drop keydown loses the `boink_c` / `else m` shape), recorded in `perf/sizes.tsv`; every other size unchanged.
- Gates: boink-test, boink-lsp-test, e2e-templates, dvui-tpl, e2e-web-1, e2e-web-2, l3-sets, parity-web, desktop-host, desktop-test-2, desktop-test-3, sizes pass.

### T13b: the windowed list in table form on the macOS engine adapter (docs/TEMPLATE_TARGETS.md T13b, C3; docs/BOINK_MACOS_HANDOVER.md 1.7)

- `packages/macos/Mac.roc`: `Mac.ListWindow` (`Lift.Window` in rows), `Mac.list_window(rows)` (`row` 1, `stripe` 1) and `Mac.each_window(props, lens, key, win, item)`. It is a `list` with `Lift.window_scroll` (the event data is "FIRST COUNT" in rows) over `Lift.each_window`. The spacers are `list-gap` elements with a `rows` hole: Lift's spacer text without its `px` suffix. A `list-gap` with `rows` = n is n table rows that are not mounted. So the first gap gives the start index, the `row` children give the rows in sight, and the sum gives `numberOfRows`. No value is in points, and there is no filler.
- C3 with proposal A4 of T4w: no change to `packages/core`, to `hostlib/engine` or to the adapter code. Proposal E1 (spacer values in rows in `Lift.each_window`) was not taken, because it changes the spacer contract of web, desktop and DVUI to remove a suffix that Mac.roc removes in one line.
- `boink_engine.h` and `ops.zig`: the C3 record form for the Swift applier (T14). A `list-gap` makes no view. Each place of the window is a CLONE of an anchor template, and its `row` or `list-gap` is the CLONE of a switch branch.
- Tests: `platforms/macos/engine/adapter_test.zig` has 2 new tests (in `zig build macos-engine-test`), a `Mac.each_window` fixture over 100 rows and over 100,000 rows with the T4w steps. After each step, the replay equals the reference. The table that is read from the records alone has the list length, the start index and the row count of the plan, and each mounted row at its index. There are 0 values in px and 0 STYLE records. A one-row scroll is 6 records [measured]. `roc test packages/macos` has 2 new expects (the gaps in rows, the pinned row) with the render law.
- Mutants (each capped): `px` after the count and `stripe` 2 in the fixture, and Mac.roc without the `px` strip and with `stripe` 2. Each one fails its test.
- Not done: the Swift side (T14), and a `.boink` form of a windowed list.

### E8c: the DVUI host plays `dvui.Tween` (docs/BOINK_CONSOLIDATE.md E8c)

- `platforms/dvui/host/tween.zig` (new, pure state, no DVUI import): the spec parser (the wire of `Tween.roc`; a `css` kind, no `frames=`, an unknown property or easing word give one check line per distinct text and do not play), the 11 easings of `Tween.Easing` (DVUI's formulas; the DVUI build checks at compile time that each word names a `dvui.easing` function), and the player: one play per node, values at `easing(p)` with the frames mirrored for an outro, ends (an outro's last play gives its leaving block back), reversal from the current progress (revival, and an outro over a running intro), reduced motion (no play without `always`; a leave goes at the next tick).
- Engine adapter (`engine/engine.zig`): the shared engine's hooks `intro`, `leave`, `revive` go to the tree; the player calls `Core.left` in process; a leaving block's tasks are canceled when it leaves (`onLeave`), not when it is freed. The DVUI host has leaving blocks now; an app with no `data-boink-*` attribute behaves as before.
- Tree (`tree.zig`): a `data-boink-*` attribute is no prop (no "unknown prop" line); `Flags.anim` on nodes with one, `Flags.leaving` on the top nodes of a leaving range; the canonical dump skips leaving nodes (the render law); `tweenTick`, `tweenAt`, `isLeaving`, `leavingCount`.
- Draw (`walk.zig`, `widgets3.zig`): each frame ticks the player on DVUI's frame time; a node with a `data-boink-*` attribute is always drawn in a `TweenBox` (stable DVUI ids, R4) that takes the node's layout options, moves by `dx`, `dy` and reports and clips the `height`, `width` fraction; the play's alpha multiplies the node's; plays count as transitions and ask for frames only while they run (idle: 0 frames). A leaving range is drawn but its results are dropped, it is out of the tab order, the script driver's hit test skips it, and a culled list neither counts nor draws it (R3).
- Clocks: headless, the simulation's (`sim`, `advance`; `--run`: the monotonic clock each turn); the walk, DVUI's frame time. In the script driver a step other than `advance`, `frames`, `bench` takes no time for the plays, so one script runs in both.
- `Dvui.roc`: `Dvui.intro`, `Dvui.outro`, `Dvui.in_out` (`Tween -> Prop(s, w)`; `in_out` because `Dvui.transition` is the color transition). FLIP (`Dvui.animate_items`) is E8e.
- Script verbs (docs/dvui/TESTING.md): `expect tween SEL "alpha=.. dx=.. dy=.. height=.. width=.."`, `expect leaving N`; headless `motion reduce|full` and `expect transitions N`; under DVUI `advance MS` also runs MS / 100 frames; `expect walk_ratio R` (the fastest frame of the last bench over the one before). They read the values the draw uses.
- Tests: `tests/dvui/apps/tween.roc` with `tests/dvui/scripts/tween.txt` (fade both ways, the outro and the law, revival, fly with outCubic `dy=2.5` at 100 of 200 ms, slide, custom, a global intro, reduced motion and `always`, a spec with no frames) in `dvui-test-engine` and `dvui-test-walk`; `tween-walk.txt` (style and rect goldens half way, the walk time of 100 plays) in `dvui-test-walk`; `examples/dvui_tpl/fade` in `dvui-tpl`; unit tests in `tween.zig` (3) and `tree.zig` (1).

### Q3i: a block button fits its content on the desktop (docs/gpu/blitz-design.md 12, "Q3i")

- Blitz patch 0053 (`platforms/desktop/patches/blitz`): a `<button>` or a button `<input>` laid out by block layout uses `fit-content` for a computed `auto` inline size, as HTML 15.5.3 (button layout) says: "If the computed value of 'inline-size' is 'auto', then the used value is the fit-content inline size." A `display: block` button is now as wide as its content, as in Chromium, not as wide as its container. Flex and grid items stay stretched and an absolutely positioned button keeps Blitz's sizing (Chromium does the same; browsers differ from the spec there, so it is not patched).
- Tests: blitz-tests `button_fit_content` (4 tests, 2 fail without 0053); `tests/desktop/queue/buttons.txt`, a new Blitz script with the rects Chromium gives for the same markup.
- `tests/parity/flip`: both twins drop the `width: 100px` workaround from `button`.
- Gates: the desktop host build, desktop-test-1, -2 (ui 116 of 116) and -3 pass, each in a 16 GB, 600 s scope; `cargo test -p blitz-tests --test all` 512 passed and the same 2 failed as before (`inline_svg_restyle`). `scripts/parity-web.sh` (every flip script included) passes.

### E8d: the animation directives on the DVUI target, engine `dvui.Tween` (docs/BOINK_CONSOLIDATE.md E8d, partial)

- DVUI schema (`packages/dvui/boink.zon`): `.engine = "dvui.Tween"`; the 4 directive entries `transition:`, `in:`, `out:`, `animate:` (the fields of the html entries with `Tween.transition`, `Tween.intro`, `Tween.outro`, `Tween.animate`, the arg pattern `Tween.{arg}`, the attributes `data-boink-t`, `-in`, `-out`, `-animate`, the modifiers `local`, `global`, `always`; `animate:` only on the root element of a keyed each item); the arg sets `anim` (`fade`, `fly`, `slide`, `custom`) and `animate` (`flip`). No `fold` templates: DVUI has no dev level 2. No `css`, `scale` or `blur`: `in:scale` on DVUI is a `roc check` error at the arg.
- `<label in:fade>` on the DVUI target lowers to `Tween.intro(Tween.fade({}))`, and the generated module imports `dvui.Tween`. No boink code change: the schema data only.
- The DVUI host does not play the specs yet (E8c).
- Tests: new golden `tests/boink/target_dvui_anim` (`run.sh`: `Tweens.roc`, `Tweens.roc.map`, `Tweens.explain.txt` with each static row ending `(dvui.Tween)` or `(<script>)`, and `roc check` against the DVUI platform): each built-in kind once, a `<script>` kind `spin : {} -> Tween`, `|global`, `|always`, `animate:flip` in a keyed each. `tests/boink/err_anim_no_engine` is removed (the dvui target has an engine now); its hint test is the gen unit test "no animation engine", on a test schema with no engine. New unit tests: gen "the dvui target lowers `in:`, `out:` and `animate:` with dvui.Tween", lsp_analyze "on the dvui target, the Tween kinds and the <script> functions of type Tween after in:". schema.zig: the DVUI engine and its 4 entries (2 assertions changed).
- New example `examples/dvui_tpl/fade` (`app.roc`, `Fade.boink`: a fade-in and a leave, `fade({ duration: 200 })`). It builds with `boink build` and passes `boink check`. Its script `fade.txt` uses the E8c verbs `expect tween` and `expect leaving`, so it is not yet in the `dvui-tpl` app list (pending E8c).
- Docs: docs/BOINK_SCHEMA.md 19.0, 19.1, 19.4; docs/dvui/TEMPLATES.md (section "Animation directives"); docs/ANIMATION_ENGINES.md (E8 rows); docs/BOINK_CONSOLIDATE.md E8d.

### EACH KEY: a key that reads the index is a boink error (docs/TEMPLATES_DESIGN.md 4.4)

- Bug (found by the desktop session): `{#each xs as h, i (i)}` was accepted, and the keys hole was `.map(|h| boink_str(i))` with `i` not bound. The pinned roc then crashed in `boxy_lowering`, in `roc check` too, with no message.
- Now an `{#each}` key that reads its index anywhere (`(i)`, `(i.to_str())`, `(h.n + i)`) is the error `EACH KEY` at the use of the index: "The key reads the index `i`: a key by index follows the place, not the item, and the keys hole does not bind the index. Key by a field of the item (`(h.id)`)." A field of the item with the name of the index (`(h.i)`) is not the index and compiles. The language server shows the same error (it runs `gen.compile`).
- Why: a key by index gives the identity of an each with no key, so it is not useful. The message names only the field fix: an `{#each}` with no key is already an error (`{#each}` needs a key).
- An outer index in an inner key (`{#each hs as h, i (h.id)}{#each h.subs as s (s ++ i.to_str())}`) stays allowed: the keys hole binds it (`i = env.get(d) ?? 0`).
- Tests: golden `tests/boink/err_each_index_key` (`run.sh`: `Bare.boink`, `Method.boink`, `Mixed.boink` fail with exactly `messages.txt`, `method.txt`, `mixed.txt`; `Field.boink` compiles; the language server checks `messages.txt` against `Bare.boink`); unit test gen "each key (4.4)" (5 bad keys with the title, text and place, one with `select=`; 3 good keys). A mutant without the check (16 GB, 600 s scope) fails both: the 3 bad forms of the golden exit 0, and the unit test.
- Gates (worktree on master `b4aaf46`): `zig build boink-test` (with the boink unit tests; every other golden unchanged) and `boink-lsp-test` pass.

### T12: `platforms/macos/main.roc`, the macOS Roc platform (docs/TEMPLATE_TARGETS.md T12, docs/BOINK_MACOS_HANDOVER.md 1.6)

- `platforms/macos/main.roc`: the Roc platform of the macOS target, on the op list from the start (decision D7). It requires `init!`, `ops` and `view`. `roc_view` is `ops(ctx_for)`, so the host never builds the `View` tree; `roc_render` (`View.render`) stays for the T13 replay; `roc_inspect` for test scripts; the drop functions of the desktop platform for the glue layouts. Target `arm64mac`: `libhost.a`, the app, libobjc and the AppKit, CoreFoundation, CoreGraphics, Foundation and QuartzCore stubs from the Mac's SDK (`platforms/macos/targets/`, git-ignored).
- `platforms/macos/Host.roc`: effects stage 1 in the web form (a reply is a boxed function, no fibers): `roc_timer`, `roc_cancel`, `roc_log`, `roc_edit` (W5 edit reports) and `roc_fail` (HTTP, digest and URL get a failed reply until effects stage 2, T17). `Task` and `Ctx.access!` crash with a message: no tasks before T4f and T17.
- Examples: `examples/macos/counter_tpl` and `examples/macos/todos_tpl` (`.boink`; todos: add in a `form`, toggle with `bind:checked`, a `segmented` filter through `keep_if`, delete, a count, a keyed `{#each}` in a `list`), and `examples/macos/counter`, the L3 counter (`Mac.roc` builders, `ops = |c| Template.lower_checked(view, c)`, one `expect` of its render).
- Tests: `scripts/boink-test.sh` also reads `examples/macos/*/`: `boink check` of the template apps, `roc check` and `roc test` of the L3 apps (a `roc_test` helper, shared with the golden cases). `tests/boink/target_macos` checks on `platforms/macos` (BOINK_SCHEMA 21.8 point 1) and has a new step: an app without `ops` fails `roc check` with the missing definition `ops`.
- Mutants (each in a 16 GB, 600 s scope, each check with a time limit): no platform file (the L3 counter, `target_macos`, and both `boink check`s fail); the platform without `ops` (it lowers `view` again): every check passes except the new step of `target_macos`, which kills it.
- Not checked on Linux: the link (`libhost.a` does not exist before T13 and T14; the Swift runtime stubs are not in the input list yet), that the host defines each hosted symbol, and any run.
- Docs: TEMPLATE_TARGETS.md T12 done; BOINK_MACOS_HANDOVER.md 1.2 and the new 1.6 (the platform interface); BOINK_SCHEMA.md 21.8 point 1 done.
- Gates: `zig build boink-test` passes (with the new checks). `scripts/perf-record.sh sizes` was not run: the permission was denied. T12 changes no web app, `packages/core`, engine or host file, so no recorded size can change [inferred].

### E8a: animation bits in the `.tree` output (docs/BOINK_CONSOLIDATE.md E8a)

- `hostlib/engine/compile.zig`: the `.tree` output (the DVUI host; T18 macOS later) sets a template's `anim` bits as the HTML output does: a static `data-boink-t`, `-in`, `-out` or `-animate` attribute of its own elements (`animBits(name, value)`, a last token `global` sets the global bit of its side) and an attribute hole with one of these names (`animBits(name, null)`). Before, `anim` was always 0 there. The `dvui.Tween` attach functions (E8b) give these attributes; the DVUI tween player (E8c) reads the bits.
- No behaviour change yet: the engine reads the bits only when the host has a `leave` hook, and the DVUI host has none until E8c. The HTML branch is unchanged, so HTML output and web sizes are byte-identical.
- Tests: 2 unit tests in `compile_tree_test.zig` (static marks with and without `global`, a nested element, an each item's `animate`, unrelated attributes; an attribute hole marks and a style hole does not); 4 mutants killed (each a one-line change of `compile.zig`).

### T11: `packages/macos`, the macOS vocabulary and boink schema (docs/TEMPLATE_TARGETS.md T11, docs/BOINK_SCHEMA.md 21)

- `packages/macos/Mac.roc` replaces `Words.roc` (T10): one vocabulary module `Mac` with the 22 look types and `*_word` encoders of upstream `platform/Ui.roc`, `View.node` builders for the 22 elements (`vstack`, `hstack`, `form`, `box`, `scroll`, `list`, `row`, `text`, `button`, `submit_button`, `text_field`, `text_area`, `checkbox`, `slider`, `dropdown`, `segmented`, `image`, `asset_image`, `progress`, `busy`, `shortcut`, `divider`, `spacer`, `hover`), typed props with markers and capabilities as in `Dvui.roc` (`Mac.button([Mac.placeholder("x")], [])` is a compile error that names `accepts_field`), the shortcut types (`Shortcut`, `Modifier`, `Key`) and encoders (`keys_word`, `shortcut_word`, `key_word`), `FieldBezel` and `choices_word`. 10 `expect`s: the 5 ported from upstream and 5 new (shortcuts, bezel and choices, and three `View.render` checks of the builders). `packages/macos/main.roc`: the package, imported as `macos`.
- Names: an element is the upstream element without `ui-` (`text-field`), an attribute has the upstream name (`text-style`), so the Swift views of T10 read them as they are.
- `packages/macos/boink.zon`, the `macos` target (platform directory `platforms/macos`, `View.node`, the op list): closed, 22 elements with their attributes and the frame on every element; live values (kind 12) for what the user edits; `checked` and `enabled` as the words `true` and `false`; events `click`, `input`, `change`, `submit`, `select`, `hover`, `key`; `bind:value` on 5 controls and `bind:checked` on `checkbox`; 37 typed entries with the `Mac.*_word` encoders and the words of the grammar.
- Keys (C4): a schema attribute, not `onkeydown` with a prevent rule. `<shortcut keys={[Cmd(N), Plain(Escape)]} onkey={|k| ...} />`: `keys` is typed (`Mac.keys_word`), the `key` event carries the word of the shortcut heard (`cmd+n`). The host takes a listed shortcut before AppKit sees it; a shortcut with no Command or Control key does not match while a field edits text. Why: a Roc handler cannot return "prevent", so a prevent rule needs a static key list anyway; only listed keys cost a turn; the keys are typed (docs/BOINK_SCHEMA.md 21.2).
- boink: a typed entry can name a `tag` and wins over the entry with no tag (`align` is `Mac.HorizontalAlign` on `vstack` and `form`, `Mac.VerticalAlign` on `hstack` and `row`; `bezel` of `text-field` is `Mac.FieldBezel`); `typedOf(tag, name)` in gen (the hole and the word check) and in the language server (word completion). An element can be a table (`.table = true`, `list`): each item of an `{#each}` in it is one element, else `TABLE ROW` at the second element, at another node (`{#if}`, text, ...) or at the `{#each}` of an empty item.
- Build: the module `macos_boink` beside the other schemas in `build.zig`, `zig/boink/build.zig`, `scripts/desktop.sh` (boink and `specs_app`), `scripts/dev-desktop.sh`, `scripts/package-desktop.sh` and `tests/desktop/dev/run.sh`.
- Tests: golden `tests/boink/target_macos` (every element and typed attribute, both tag entries of `align` and `bezel`, `bind:`, `onkey`; `--target=macos` and the platform line of `platforms/macos` give the same files; explain; `roc check`); `tests/boink/err_target_item_roots` (an item with 2 top-level elements, an `{#if}` at the top of an item; `--target=html`: the `{#if}` compiles and 2 elements fail with `ONE ROOT`); unit tests: schema "macos (T11)", "typed entries by tag", gen "targets (T11)", lsp "the words of a typed attribute by element (T11)".
- Docs: docs/BOINK_SCHEMA.md 21; docs/TEMPLATE_TARGETS.md T11 done, the 1.4 line counts, the Keys row of 3.5; docs/BOINK_MACOS_HANDOVER.md: upstream `1b4142f` (107 commits after `15f3a0e`) with the line counts of the host files in 1.4, the new examples `player`, `starter` and `visualizer` in 3.1, the upstream specs `tests/specs/*.scm` in S5, the "Should" line and O10, and the key design in C4 and O2; `platforms/macos/UPSTREAM.md`: the `Mac.roc` row.
- Mutants (each in a 16 GB, 600 s scope): the table rule off; a tagged typed entry for any element; `list` not a table; `keys` without its encoder; the language server's word completion without the tag; a wrong platform directory. Each is killed (boink or lsp unit tests, `err_target_item_roots`, `target_macos`). `err_target_item_roots` fails with the boink of master.
- Gates (worktree on master `c4a1137`): `roc test packages/macos` (40 of 40), `zig build boink-test`, `boink-lsp-test`, the boink unit tests, `scripts/macos-upstream-check.sh`, the `specs_app` tool build. The output of the 77 tracked `.boink` files (gen, map, emit, explain, explain `--json`) is byte-identical to the boink of master. Sizes (`scripts/perf-record.sh sizes`): every size equals the record.

### H1: uncapped paths, write sets as set ids (docs/BOINK_CONSOLIDATE.md 12)

- The engine keeps every path that a read or write set names, with no cap (it kept 63). A write set is a list of path ids, carried in the same `u64` as before: 0 (nothing), `ALL` (all) or its set id + 1. The hosts still make only 0 and `ALL` themselves, so no ABI changes (web, desktop C ABI and Rust, DVUI).
- No write is "all" because of a table limit any more. Read paths past the first 63 still share bit 63, which every write of something wakes; H3 (read pages) removes that.
- `compile.zig`: `pathSet` over one byte list of paths (`PTEXT`); `writeSet`, `newSet`, `joinSets` (the acts of one event), `setIds`, `pathAt`, `nextPath`; `maskOf` and `hasItems` loop over a set's ids. `engine.zig`: the stats count `ALL` sets; a dev swap keeps the paths and sets (a pending reply keeps its id), `freeAllTemplates` frees them at exit; the check host's `.items` message lists a set's paths.
- Tests: 4 new unit tests (`compile_html_test.zig`: past 63 read paths, 70 write paths, joins; `engine_dev_test.zig`: dev swap keeps the sets); 4 mutants killed (a write past 63 paths is all again; `joinSets` keeps one side; no dedupe of path ids; a dev swap frees the sets).
- H0 synthetic apps (clean worktree, check host): wide1k 93,940 and deep1k 94,041 hole calls (from 99,699 and 99,751), every write equal to the H1 model, law `ok 101`. `experiments/h0-places/analyze.py`: its `hlite` model is H1 + H1b, not the H1 estimate.
- Size: +446 to +454 B per web app (`--opt=size`), +482 B for the speed build; under every budget, over the +300 B estimate of 12.7. host.wasm +553 B: `node` +199 (the second pass for the edit set), `newSet` +178, `nextPath` +60, `writeSet` +59, `pathAt` +44, `maskOf` +34, `pathSet` -21. H3 re-checks it. `perf/sizes.tsv` updated.
- Gates: engine unit tests, `boink-test`, e2e-web-1/2, l3-sets, parity-web, dvui-test-engine, desktop-host, desktop-test-1/2/3 pass on master after the rebase; before it also boink-lsp, sizes, dvui-check, dvui-test-sched/walk.

### HP: every handler starts with a parameter, `|e|` or `|_|` (boink 0.15.0, docs/TEMPLATES_DESIGN.md 4.5)

- **Breaking** (user decision 2026-11-26): in a `.boink` template every handler attribute starts with a lambda-style parameter, then its statement body. `onkeydown={if event == "Enter" { rows = rows.append(row(next)) }}` is now `onkeydown={|e| if e == "Enter" { rows = rows.append(row(next)) }}`; a handler that does not read the event is `onclick={|_| count = count + 1}`. The body is still a statement body (statements split by `;`, `if c { ... } else { ... }`, writes, `drop(...)`, edit statements). The implicit name `event` is gone and is no longer a reserved name; `ctx`, `model`, `m`, `env`, `d`, `ev` stay reserved.

| Rule | Detail |
|---|---|
| Where | `on<event>={...}`, with or without a mode modifier (`onkeydown\|shape={\|e\| ...}`), and `on={...}` of a `<boink:...>` subscription. Not `bind:`, not a static directive, not another `{...}` |
| Parameter | One lower-case name or `_` between two bars (spaces allowed). The name binds the event data (`Str`, or a subscription's own type, as `F64` for `<boink:frame>`) in the body only. `_` binds nothing |
| No parameter | `HANDLER PARAMETER` at the attribute, with the start rewritten: `` `onclick` needs a parameter before its statements: write `onclick={\|_\| count = count + 1}`. `` The hint gives `\|event\|` when the body reads `event`, so the old body works as it is |
| Two parameters or a pattern | `HANDLER PARAMETER` at the first bar: one name, or `_` |
| Shadowing | `NAME CLASH` at the parameter when it equals a model field (with the field's place), a prop, a reserved name, a template name in scope (with its place), or a `<script>` name (with its place). A Roc keyword is `HANDLER PARAMETER`; a name starting with `boink_` is `NAME CLASH` |

- Parser (`zig/boink/src/parse.zig`): `Attr.param`, and `handlerParam` (on text, so the language server reads the parameter the same way). For an `on` attribute the expression is the body after the bars, so every source place of a handler (messages, `boink explain`, the map) is in its body.
- Generated code: the handler's prelude binds the parameter's name (`e = ev`, `t = F64.from_str(ev) ?? 0`); `|_|` and an unused name give no line. A `bind:` handler binds the internal name `boink_bound` (it was `event`), so a model field may now be named `event`. Write sets, drop self, edit reports, labels, the DVUI view lowering, `boink explain`, source maps and dev level 2 do not change (the goldens differ only in the version line, source columns and the prelude names).
- Language server: completion in a handler offers the parameter's name (with the event's type), not `event`; nothing in the bars or for `|_|`. Hover on the parameter in the body gives `name : Str` (an element) or the subscription's type (`t : F64`). The `on<event>` items say "handler: `|e|` (or `|_|`), then statements".
- Migration: every `.boink` file of the repo outside the desktop and editor trees (`.tmp/hp/migrate.py`): `|_|` when the body does not read `event`, else `|e|` with `event` renamed to `e` in the code of the body (not in strings). Inline templates in the gen and lsp unit tests, `tests/e2e/dev_web.mjs`, `scripts/dev-desktop.sh` and `tests/lsp/client.py` (the handler positions) follow.
- Docs: docs/TEMPLATES_DESIGN.md (4.4 names and rules, 4.5 grammar and a table of the parameter rules, 4.7 subscriptions, the lowering table, 7 messages), docs/BOINK_SCHEMA.md, docs/dvui/TEMPLATES.md, docs/ANIMATION_DESIGN.md, docs/COLOR_SCHEME_DESIGN.md, and the handler examples of BOINK_TASK_WRITES, BOINK_LAYERS_AND_TEMPLATES, BOINK_TABLES, BOINK_CONSOLIDATE.
- Tests: error goldens `tests/boink/err_handler_param` (no parameter), `err_handler_shadow` (a parameter equal to an item), `handler_param` (a golden with `|_|`, a named parameter and a subscription parameter); gen unit test "handler parameter (4.5)"; parse unit test "a handler's parameter"; lsp unit tests (completion, hover, `|_|`).
- Mutants (each `zig build boink-test`, capped at 600 s): a handler with no parameter accepted (no error, no binding); `event` bound in every handler as before; the parameter's name ignored (a fixed name `e` bound). Each fails the gen unit test "handler parameter (4.5)".
- Gates: `zig build boink-test`, `boink-lsp-test`, `test`, `e2e-templates`, `e2e-web-1`, `e2e-web-2`, dev-web, `scripts/parity-web.sh`, `dvui-check`, `dvui-test`, `dvui-tpl` (counter, todos, form, typed, labels) pass. Sizes (`scripts/perf-record.sh sizes`): every size equals the record.
- With the desktop session's OK: `tests/desktop/queue/svg_tpl/Pic.boink` (3 handlers, `|_|`), `tests/desktop/dev/run.sh` (the dev keep test's `onclick={|_| filter = "all"}` edit), the doc comment of `packages/core/Motion.roc` (`<boink:frame on={|t| bar = bar.step(t)} />`), and `editors/tree-sitter-boink` (the corpus inputs of `markup.txt` and `blocks.txt`, `test/highlight/assertions.boink`, the comments of `grammar.js`). The grammar keeps a handler's `|e|` inside its expression token stream, so the expected parse trees and the generated parser do not change.
- Gates after the desktop files: the grammar tests (`editors/tree-sitter-boink/test/run.sh`: corpus, 75 templates parse, queries), desktop-test-2 (ui with `queue/svg_tpl`, sets, allocs), desktop-test-3 (dev, dev keep tpl) and `zig build test` pass.

### Specs SP2b: shared verdict goldens; every refusal in `Step.refusal` (docs/BOINK_SPECS.md 3.4)

- Each spec has a golden beside it, `DIR/NAME.verdict` (counter, locators, steps, fetch, ports): its verdict lines cut at ` # `. `scripts/spec-verdict.sh HOST SPEC OUTPUT` diffs a runner's lines with it; `BLESS=1` writes it. A runner that refuses a step of a spec prints its `test` line and one `error` line, and has its own golden `NAME.HOST.verdict` only while it refuses (`fetch.web.verdict`, `ports.web.verdict`).
- `zig build spec-native` (`platforms/spec/run.sh`) runs every spec of `examples/*/specs` and `tests/spec/specs` (the app is the spec's `(setup (app ...))`, each built once) and diffs it with its golden; a mutant golden must fail.
- `zig build spec-web` (`scripts/spec-web.sh`) diffs the web lines with the same goldens (no more patched copy of the app for the native lines) and runs fetch and ports too (refused). New mutants: `Step.refusal` without its web HTTP line, and a changed golden line.
- `Step.refusal` has the web cases (HTTP stubs, ports, `expect-allocs`, `expect-tasks`, dev mode, host steps of other runners), and `Step.for_host`/`for_runner` apply it to the steps of the runner's own `only` blocks too (without the `only` hint). `tests/spec/web.roc` no longer has its own refusal list; its `error` lines are unchanged.

### E8b: `dvui.Tween`, the DVUI animation engine module (docs/BOINK_CONSOLIDATE.md E8b)

- New module `packages/dvui/Tween.roc`, exposed by `packages/dvui/main.roc` (apps: `import dvui.Tween`). `Tween :: { spec : Str }` is a nominal type of its own: it does not import `html.Anim`, and an `Anim` given to `Tween.intro` is a type mismatch.
- Types: `Easing` (11 tags, each the name of a `dvui.easing` function: `Linear`, `InQuad`, `OutQuad`, `InOutQuad`, `InCubic`, `OutCubic`, `InOutCubic`, `InSine`, `OutSine`, `InOutSine`, `OutBack`); `Frame` (`alpha`, `dx`, `dy`, `mx`, `my`, `height`, `width`, each with the node's own state as its default, so a misspelled field is a `roc check` error at the call).
- Calls: `between`, `keyframes`, `custom` (26 samples); the built-ins `fade`, `fly`, `slide`, `flip`; the modifiers `always`, `global`; `text`; the attach functions `transition`, `intro`, `outro`, `animate`, which give `Static("data-boink-t" / "-in" / "-out" / "-animate", spec)`.
- Wire: `tween duration=D delay=D easing=WORD frames=F [always] [global]`. `Tween.fade({})` is `tween duration=400 delay=0 easing=linear frames=0%25{alpha:0}` (61 B).
- The DVUI host does not play these specs yet (E8c). The schema entries come with E8d.
- Tests: 22 expects in `Tween.roc` (`roc test packages/dvui`: 180 of 180). New typing cases in `tests/dvui/typing` (`zig build dvui-check`): `ok_tween.roc` checks clean; `bad_tween_frame_field.roc` (a `Frame` field `alpa`) and `bad_tween_anim.roc` (`Tween.intro(Anim.fade({}))`) fail with a type mismatch at the argument. Two mutants (the easing word of `OutCubic`, the order of `dx` and `dy`) fail expects.
- Release sizes: no web build input changes (no web app, `packages/html`, `packages/core` or `platforms/web` file imports `packages/dvui`). `scripts/perf-record.sh sizes` was not run in this step.

### Targets T10: the roc-native-macos import (docs/TEMPLATE_TARGETS.md 5.2, 3.6)

- Upstream: roc-native-macos `1b4142f6f5ceea9915662bfb3568bdb12b0230c9` (2026-11-25, the latest `main`), 107 commits after `15f3a0e` of TEMPLATE_TARGETS 1.4. `platforms/macos/UPSTREAM.md` names it and has a row for each file: here, upstream path, kept, changed or dropped.
- `platforms/macos/host/`: `Views.swift`, `Frames.swift`, `Hover.swift`, `Assets.swift` (kept) and `Lists.swift` (changed: one comment named the roc-signals op `INST`). They are extensions of upstream's `Host` and do not compile alone; UPSTREAM.md lists the names they use from files not taken, for T14.
- `packages/macos/Words.roc` (changed, from upstream `platform/Ui.roc`): the 22 look types, the 22 view `*_word` encoders and `hex6`, in one type module `Words`, with 5 of their `expect`s. `roc check packages/macos/Words.roc`: no errors; `roc test`: 5 of 5 pass. The builders are not taken (T11 writes them as `View.node`). The 4 surface encoders are dropped (`ui-surface` is not in T10).
- Dropped: `host/Keys.swift`, as C4 says: it decodes roc-signals keymaps, and boink has none. T11 makes the key design.
- Licence: `platforms/macos/LICENSE-UPL` (the upstream `LICENSE`, UPL 1.0, with its copyright line); `platforms/macos/THIRD_PARTY_LICENSES.md` (the upstream file less the entries of parts not taken: no entry is left, and a table says why each went). Each taken file starts with `From roc-native-macos <commit>, UPL 1.0 (see platforms/macos/LICENSE-UPL)`.
- New check `scripts/macos-upstream-check.sh`, CI step `macos-upstream`: the licence files, the `Commit:` line of UPSTREAM.md, the header line and a row for each taken file, a file for each kept or changed row, and no roc-signals name in a taken file (the project name, its engine API `Engine`, `Signal(`, `Elem(`, `Wire`, `Worker`, `attr_s`, the wire op codes that boink does not have, keymaps and chords, the Roc and Swift glue).
- Mutants, each fails the check: `INST` put back in `Lists.swift`; `import Engine` in `Words.roc`; `Keys.swift` taken as it is; `LICENSE-UPL` removed; the `Hover.swift` row removed; a wrong commit in a header line.

### Specs SP1c: effects natively on a test-only spec platform (docs/BOINK_SPECS.md 16.11)

- New test-only platform `platforms/spec/`: a web app is built against it with `roc build --replace-dep ./platforms/web/main.roc ./platforms/spec/main.roc` (no app source change) and linked with its small host (a cell of boxed values, stdout, argv, file reads). `Task` and `WebSocket` have the web API (children run at once; no network). No release build names it.
- Core `TestHost`: `Sent`, `recorder` (a `Ctx` that records sends), `reply`, `Block` (a reply takes the env of its block now and is dropped when its item left), `dispatch_given` and `CtxCall`. `dispatch` is unchanged for callers.
- `packages/spec`: `Native.run!` runs a spec with effects. The steps stay pure (`Native.check` and `roc test` unchanged); `run!` calls each Ctx handler a step reaches with the recording `Ctx` and replays the step with its model. Requests wait for `run-effect N`, `expect-pending-effects N` counts them, timers fire on `advance`, `emit-port` runs Ctx port handlers, `expect-port-sent` reads the outbox, URL changes move the location, tasks run after the step. `Step.for_runner`; `Native.check` refuses the effect steps with the reason that `Native.run!` runs them.
- `zig build spec-native` (`platforms/spec/run.sh`), part of `zig build test`: new specs `examples/fetch/specs/fetch.scm` (29 steps) and `examples/ports/specs/ports.scm` (11 steps) and the counter spec pass natively. A mutant reply that drops the response body fails the fetch spec.
- Release sizes unchanged (`scripts/perf-record.sh sizes`).

### SP2c: the test clock out of the release runtime.js (docs/BOINK_SPECS.md 6.1)

- Rule: test-only code costs a release build nothing, as `platforms/spec` does. The SP2 test clock (`manual-time`, `app.advance`, `app.tick`) is no longer in `platforms/web/www/runtime.js`; that file is again byte-equal to its state before SP2, with no hook for a clock.
- New test-only script `platforms/web/www/test-clock.js`. `serve.mjs` (the dev server of the check host) puts `<script src="test-clock.js">` before the first script of the page only when the page URL has `manual-time`; no release page loads it. It replaces the page's `setInterval` and `clearInterval`: an `every` source waits for `testClock.advance(ms)`, which ticks each interval at the multiples of its period on a clock that starts at 0. In a tick, the first `Date.now()` gives the clock's time (the data of the source, as the native runner). `testClock.tick(ms)` is `tick-interval`.
- `tests/spec/web.roc`: `advance` and `tick-interval` call `testClock`; a page with no test clock fails these steps (not the page load).
- `scripts/spec-web.sh`: a second mutant, a page URL with no `manual-time` (so no test clock), must fail the compare of `tests/spec/specs/locators.scm`.
- Size: runtime.js 83,672 -> 82,122 B raw (-1,550), 23,306 -> 22,847 B Brotli (-459), the sizes before SP2; wasm unchanged. `test-clock.js` (2,092 B raw, 865 B Brotli) is not in a release build.
- Tests: `zig build spec-web` gives byte-equal verdict lines, native and web, on `counter.scm` (11 steps), `locators.scm` (16) and `steps.scm` (18). Both mutants are killed: no `#app` scope (fail at step 1 of counter), no test clock (fail at step 9 of locators, `advance 250`). `e2e-web-1` (26/26), `e2e-web-2` (27/27) and `scripts/parity-web.sh` pass.

### SP2: the web spec runner (docs/BOINK_SPECS.md 6.1)

- `tests/spec/web.roc` (basic-cli, roc-playwright 0.15.1, `packages/spec`): `web FILE.scm...` runs each spec against the web build of its app (`(setup (app "DIR/NAME.roc"))`, served at `/NAME/` on the check host) in one headless Chromium, one page load for each spec, and prints the verdict lines of BOINK_SPECS 3.4. Locators search `#app`: `role=R[name="N"s]`, `internal:label` (aria-label, aria-labelledby, `<label>`), `internal:text`, `internal:testid`, `css=`; `:nth K` is `nth=K`, else one match only. `navigate` is an in-app move (`history.pushState`, then `popstate`); `back` and `forward` stay inside the moves the spec made. The Boink checks read the check host (`app.law`, `app.promises`, `app.stats`, `app.liveBlocks()`, `app.subs()`). Not run on the web yet, refused with an `error` line as `Step.for_host` refuses: HTTP stubs, ports, `expect-allocs`, `expect-tasks`, dev mode (SP5).
- `tests/spec/Missing.roc`: the steps roc-playwright has no call for, as `evaluate!` (`focus`, `blur`, `select-option`, `submit`, `pointer-down`, `expect-focused`, `mark-node`, `expect-same-node`). The element is the one Playwright's engines find: `Missing.on!` numbers the elements under `#app`, reads the number with the strict `attribute!`, and removes the numbers before the script runs. The list of the roc-playwright calls that would replace it is in BOINK_SPECS 6.1; nothing went upstream.
- `platforms/web/www/runtime.js`: a test clock on the check host, only with `manual-time` in the page URL. An `every` source then waits for `app.advance(ms)`, which ticks it at the multiples of its period on a clock that starts at 0, with the clock's time as the data, as the native runner; `app.tick(ms)` is `tick-interval`. Without `manual-time` both are `null` and nothing else changes. Size: runtime.js 82,122 -> 83,672 B raw (+1,550), 22,847 -> 23,306 B Brotli (+459), under the budgets (84,992 and 23,680).
- Tests: `scripts/spec-web.sh` (`zig build spec-web`, about 40 s) runs `examples/counter/specs/counter.scm`, `tests/spec/specs/locators.scm` (each locator kind once, the test clock, `navigate`) and `tests/spec/specs/steps.scm` (each `Missing.roc` step and `press`) on the native runner and on the web runner: the verdict lines are byte-equal (11, 16 and 18 steps). Its mutant (the `css` locator without the `#app` scope) fails at step 1 of the counter spec. The test page `tests/spec/spec_page.roc` runs both its specs natively in `zig build test`.

### DL1: `every` ticks in the DVUI host; boink's DVUI target scripts in CI (docs/BOINK_CONSOLIDATE.md DL1)

- Bug fix (allowed under the DVUI freeze): the DVUI host never started a timer for an `every` subscription (`Dvui.every`, `<boink:every>`); only a script's `fire every every "N"` reached it. `platforms/dvui/host/tasks.zig` now ticks each mounted `every` at the multiples of its period on a clock that starts at 0 (BOINK_SPECS 5, as the native runner). In the simulation `advance MS` ticks them in time order with the timers (a tick before the timers due at the same time); in real mode (`real`, `--run`, the window loop) each turn ticks those whose multiple passed since the last turn (once when it fell behind), and `waitBound` and the turn's wait count the next tick. Ticks at the same time go in document order; the handler's data is the tick's time in ms (the virtual clock, or the wall clock as the web's `Date.now()`). A tick is a model write (it wakes `when!`), then the render law; the trace has `every MS: tick`. Scripts without `sim` or `real` do not tick, so `tests/dvui/scripts/lists.txt` (`fire every`) is unchanged; a headless `--run` still ends when only ticks are left.
- `tests/boink/target_dvui_labels/labels.txt`: `advance 999` (0 ticks), `advance 1` (1 tick, `expect calls 1`: the `/ticks` scope runs only the ticks label), `advance 2500` (3 ticks).
- CI: `zig build dvui-tpl` (ci step `dvui-tpl`) also builds `tests/boink/target_dvui` (form), `target_dvui_typed` (typed) and `target_dvui_labels` (labels) with `roc build` and runs their scripts on the headless host, 60 s each, after counter and todos.
- Mutants: no tick (`expect calls 1` fails in labels.txt); one changed expectation in each of form.txt, typed.txt and labels.txt fails `dvui-tpl`.

### Animation engines E7: user docs (docs/ANIMATION_DESIGN.md 10, docs/BOINK_SCHEMA.md 19.0)

- docs/ANIMATION_DESIGN.md: new section 10 "Animation engines" for users: one engine per platform (`html.Anim`, the CSS engine, on the web and the desktop; DVUI has none until E8); the built-ins (`css`, `fade`, `fly`, `slide`, `scale`, `blur`, `flip`, `custom`) with their options and the calls they use; the generic calls (`between`, `keyframes`, `move`, `move_between`, `measured`, `delta`) and the wire; the symbolic FLIP delta and its limits; your own animation function as a normal Roc function (`in:spin`, `animate:glide`), the R1 search order (`<script>`, `<script module>`, import, qualified, the engine), shadowing, modifiers, errors, the language server and `boink dev`; a worked example (`Pop.pop` with an options record, `glide` on `move`, the lowering of each directive, the L3 form). A "read this first" note at the top; the rows that named `packages/core/Anim.roc`, the old kind specs or per-kind host code as current now say where the code is since E6 (history notes in 3.2, 3.3, 5.3, 8.3.1, 8.5.1, 8.5.2, 8.5.3, 8.5.7.1, 8.6.1, 8.6.2).
- docs/BOINK_SCHEMA.md: new 19.0, a table of what each schema holds (core, html, dvui: `include`, `platforms`, `builder`, `closed`, `lowering`, `engine`, the directives, the arg sets with `fold`, `typed`, `pass_prefixes`, the subs) and the rules for `engine` and `fold` per engine module. The status line, summary row 4 and section 5 say that E5 and E6 replaced the core `Anim`; 19.4 no longer names `core.Anim`.
- docs/ANIMATION_ENGINES.md: a "read this first" status table at the top (E1 to E7 done; E4 desktop and E8 open) that points to the user docs; row E7 done.
- docs/TEMPLATES_DESIGN.md (the static directives row of dev level 2): `boink dev` folds from the `fold` templates of `packages/html/boink.zon` (engine `html.Anim`), not from `packages/core/Anim.roc`; user names give level 1. docs/dvui/TEMPLATES.md: `in:`, `out:`, `transition:`, `animate:` on DVUI are the boink error `UNKNOWN DIRECTIVE` with the no-engine hint (since E5), not an unknown prop of the host.
- The worked example of 10.5 (`Pop.pop`, `glide`) passes `roc check` in a probe app (`.tmp/e7/probe/`).
- No code change.

### DL: scopes and write sets in the DVUI view lowering (docs/BOINK_SCHEMA.md 20, docs/dvui/TEMPLATES.md)

- Schema: new field `lowering` (`ops`, the default, or `view`). `packages/dvui/boink.zon` has `.lowering = .view` (freeze exception 3.4 of docs/TEMPLATE_TARGETS.md; decision D7 stays). An included schema cannot set it (a compile error).
- boink, view lowering: the DVUI platform lowers `view`, so boink now writes the labels into the view. A label scope `boink_scope("/todos /dark", ...)` (as `Lift.scope`, a local helper) goes around an element with holes (the union of its holes' sets), a text hole that is not a direct child of an element, a show, a switch, a `{#key}` (a branch root starts at the root again), an each (its keys set, then the stored mark `=`; a pair `/keys|/hole` with `select=`), a subscription (its write set), a component use and a plain view (its place). Each label is absolute. A scope is written only where its labels differ from the scope in effect. Each handler states its labels after its event (`change /todos[].done`; `/` for a handler that writes all inside a scope). A component module has none. A `.view` module has no op list, no `ops` and no `core.Template` import.
- boink explain: a row for each element whose holes share one set: `scope  <window>  reads todos dark (title and theme share it)` (JSON: `"note"`).
- examples/dvui_tpl/todos: `left : List(Todo) -> U64` and `{left(todos)}` (a helper gets the fields it reads, not `model`). Hole calls in 19 events: 73, before 131 (`Dvui.roc`: 76). Per event: typing 1 (was 5), add 7, empty add 5, toggle 5 (was 7), remove 4 (was 5), theme 2 (was 9). `todos.txt` has `expect calls` after each event. counter: 6, as before.
- Tests: new `tests/boink/target_dvui_labels` (golden, explain golden, `roc check`, and the headless script `labels.txt`: an element with 2 holes, an each with an item label and a drop self, a show, `{#key}`, a switch, `select=` under a pair scope, a subscription, a handler that writes all; law after each event). Goldens `target_dvui` and `target_dvui_typed` change (scopes, labels, no op list). Every HTML golden and release wasm is byte-identical. Unit tests: schema "the lowering (DL)", gen "view lowering (DL)" (2).
- Docs: docs/dvui/TEMPLATES.md (how boink writes the labels, the hole-call table, the rule "give a helper the fields it reads"; the row "labels and write sets" of "What a template cannot do" goes), docs/BOINK_WRITES.md 3.1 (who writes which token: the view lowering), docs/BOINK_SCHEMA.md 20, docs/TEMPLATE_TARGETS.md (D7 note, 3.4).

### Animation engines E4, desktop half: no per-kind code in the desktop host (docs/ANIMATION_ENGINES.md 18, docs/gpu/blitz-design.md 12 "E4")

- `platforms/desktop/host` reads no kind name, as the web host: a spec with `frames=` plays its frames (t, in, out: the intro rule and the mirrored outro; `data-boink-animate`: the FLIP play with the delta variables and `animation-composition: add`); a spec with no `frames=` is the `css` phases and no FLIP. `motion.rs` loses `Kind`, the closed states and default easings of `fade`, `fly`, `slide`, `scale`, `blur`, `SLIDE_*` and `FlipSpec` (code 318 to 198 lines); `blitzview.rs` loses the `flip` transition FLIP and its cancel passes (code 1,857 to 1,794 lines).
- A spec with no frames that is not `css` (an old `fade duration=200` from an app built before E5) plays nothing and gives one check line per spec text: a harness script fails on it, a window prints `[host] check: animation: spec ... has no frames= and is not css ...`. Before, such a spec on `data-boink-animate` played as the old `flip`. No app, package, test or fold template sends one.
- New desktop scripts: `parity/flip/flip_delay` (a FLIP with a delay) and `parity/flip/flip_own` (a FLIP on an element with its own transform), also on the web (new part `#e4` of the flip parity app; the other flip scripts' desktop `.expected` change only in their exit line); `queue/flip_window` (a FLIP in a secondary window whose spec was registered before it opened; desktop only).
- `scripts/dev-desktop.sh` (manual, not in CI) expects the `html.Anim` `keyframes` texts of `animate:flip` instead of the old `flip ...` texts.

### Animation engines E4, web half: no per-kind code in the web host (docs/ANIMATION_ENGINES.md 17)

- `platforms/web/www/runtime.js` knows no kind name. A spec with a `frames=` value (`keyframes`, `custom`) plays its frames; a spec with no `frames=` (`css`) has the Headless UI phases. `KINDS`, `SLIDE`, `fields`, `flipSpec` and the slide branch of `motion()` are removed. `html.Anim` sends only `keyframes`, `custom` and `css` since E6.
- FLIP: `data-boink-animate` plays the frames of its spec with `--boink-dx`, `--boink-dy`, `--boink-sx`, `--boink-sy` bound, when the element moved or changed its size. A `data-boink-animate` spec with no frames does not move (before, any kind played as the old `flip` translate).
- No behaviour change for apps on `html.Anim`: the parity scripts (56 on the web, with the new `flip_size`), `e2e-web-1`, `e2e-web-2`, `e2e-templates`, dev-web and `boink-test` pass with their old expected values. A mutant that ignores `frames=` fails 120 parity checks.
- Sizes (`scripts/perf-record.sh sizes`, record updated): `web/runtime.js.raw` 84,098 to 82,122 B (-1,976 B), `web/runtime.js.br` 23,399 to 22,847 B (-552 B); the release wasm sizes do not change.

### Web FLIP: a test for the size-only rule (docs/ANIMATION_ENGINES.md 3.1, step E1)

- New web parity script `tests/parity/flip/flip_size.txt`. It tests a FLIP where an item keeps its place but changes its size (`dx = dy = 0`, `sx` is not 1). The `keyframes` FLIP of html.Anim's `flip` plays a scale (`sx` 2, then 0.5). Before, no test covered this rule.
- `tests/parity/flip/flip_web.roc` has a new part `#size`, out of the flow at x 100, so the places and the expected values of the other flip scripts do not change. `#slist` has the items `#s1` to `#s3` with `Anim.flip` (the file's `html.Anim`, 200 ms, linear). `#swap` makes the first item 50 px wide and swaps the two others. `#unswap` gives the old width and order.
- The script is for the web only. `scripts/desktop.sh` does not run it until `flip_desktop.roc` has the same part.
- Mutant: in `flipPlay` of `platforms/web/www/runtime.js`, skip a `keyframes` FLIP when `dx = dy = 0`. `flip_size.txt` fails (`#s1` transform `none`, not `matrix(2, 0, 0, 1, 0, 0)`). `runtime.js` does not change.
- `scripts/parity-web.sh` passes: 56 scripts, with `flip_size.txt` (on 77e6014). The mutant fails only `flip_size.txt` (4 checks).

### Animation engines E6: `core.Anim` removed, every app on `html.Anim` (docs/ANIMATION_ENGINES.md 15, 16)

- `packages/core/Anim.roc` is deleted and `core` no longer exposes `Anim`; the CSS engine is `html.Anim` (`import html.Anim`). `core.AnimSpec` stays: the spec text that every engine shares. A leftover `import core.Anim` fails `roc check` ("does not name a public module").
- `packages/html/Html.roc`: `Html.transition`, `Html.intro`, `Html.outro` and `Html.animate` take the CSS engine's type `html.Anim` (they were on `core.Anim`). They stay aliases of `Anim.transition` etc. A hand-written (L3) app writes `import html.Anim` and `Html.animate(Anim.flip({}))`; its spec texts are the `keyframes` texts of E3, the same as a template app's.
- `packages/ui/Ui.roc`, `examples/todomvc/app.roc`, `examples/desktop/todos.roc`, the parity apps of `builtin`, `dialog` and `flip` (web and desktop) and `tests/desktop/queue/{guard,leave,revive}.roc` import `html.Anim`; the calls do not change. The expected values, keyframe counts and end times of their scripts do not change on either host.
- Tests: the L3 twins of `tests/boink/anim_always`, `anim_directives`, `anim_flip`, `anim_user` call `Html.intro(...)` etc. again (E5 used `Anim.intro(...)`). `tests/boink/check_map_user` uses a local `Tween` type as the other engine; roc's message now names both types (`Tween`, `Anim`), and its 3 errors are 2 lines lower. The generated goldens do not change. The type probe `tests/parity/engines/types/` (`good.roc`, `bad.roc`) is on `html.Anim` and a stand-in second engine `Tween.roc`: 3 type mismatches in `bad.roc`, each naming both types.
- The exact `data-boink-animate` text of `Anim.flip({})` is checked again on both hosts: `tests/parity/todos/todos_flip.txt` (both TodoMVC apps, web) and `tests/desktop/m3/todos-flip.txt` (desktop), the `html.Anim` `keyframes` text.
- `scripts/package-desktop.sh`: the release smoke's dev specs tool builds `markup.zig` with the 3 `boink.zon` modules (E5 made markup.zig read the schemas; `scripts/desktop.sh` got the same fix in `3b07c64`).
- Sizes (`scripts/perf-record.sh sizes`, record updated): `web/size/todomvc.wasm` 113,973 to 114,086 B against the base (+113 B, the `html.Anim` flip text, as `todomvc_tpl` at E5); the other 11 sizes do not change. The record had 115,100 B for `todomvc` and 327,289 B for `widgets` (now 323,909 B): earlier commits made both smaller without updating it.

### Animation engines E5: the animation directives per frontend, user kinds, fold templates (docs/ANIMATION_ENGINES.md 14, docs/BOINK_SCHEMA.md 19)

- Schemas: `transition:`, `in:`, `out:` and `animate:` move from `packages/core/boink.zon` to `packages/html/boink.zon`. The new schema field `engine` (`html.Anim`) is the module of each `static` directive with no `module`, so another engine is one line. `.boink` templates on the web and the desktop now lower to `html.Anim` (`import html.Anim`, the `keyframes` specs of E3; the hosts play them since E1 and E2). The core and DVUI schemas have no animation directives.
- DVUI: `in:fade` is `UNKNOWN DIRECTIVE` at its place, with the hint "The dvui target has no animation engine: `in:` is an animation directive of the html target (html.Anim)". Before, it went to the host as an unknown prop (docs/BOINK_SCHEMA.md 17.7 open point 1, closed).
- boink: the arg of a static directive is, in this order, a top-level `<script>` name (`in:spin` lowers to `Anim.intro(spin({}))`), a `<script module>` name (`Sheet.spin({})`), a name of an `import X exposing [...]` line, a qualified name (`in:Spin.spin`), else the schema's pattern (`Anim.spin({})`). A script name shadows a built-in. The value rule does not change. `boink explain` adds the source to each static row: `(<script>)`, `(<script module>)`, `(import X)`, `(qualified)`, `(html.Anim)`.
- dev level 2: markup.zig has no `Anim` tables (`anim_attrs`, `anim_kinds`). Each arg of the schema has `fold` templates (the module's spec text with typed holes `${name:int|dec|css=default}`) and `inert` modifiers; each directive has `attr`. A user name gives level 1 with the reason "a static directive with a user name (a <script> function, an import or a qualified name)"; `Anim.custom`, a computed value or an option with no hole (`slide` with `axis`) give level 1 with their reasons.
- Language server: after `in:` the arg set, then the script functions whose annotation gives the engine's type (`spin : {} -> Anim`); a shadowing name replaces the built-in's detail. The hover of `in:spin` shows `Anim.intro(spin({}))` and "from <script>". The lists of `tests/lsp/client.py` do not change.
- Tests: new `tests/boink/anim_user` (golden, explain, `roc test` against an L3 twin: script `spin` on `keyframes`, qualified `Spin.spin`, `twirl` from an import, a script `fade` that shadows the built-in, `animate:wobble` on `move_between` in the module script), `check_map_user` (`html.Anim.spinn` does not exist, `Sheet.spun` does not exist, a `core.Anim` function on the html.Anim engine: all at the arg), `err_anim_no_engine`. Regenerated: `anim_always`, `anim_directives`, `anim_flip`, `todomvc` (the import line `html.Anim`, explain rows with the source), `check_map_anim` (`html.Anim.fdae`); the L3 twins of the anim goldens call `html.Anim`. Unit tests: the search order, the no-engine hint, the fold test against `packages/html/Anim.roc`'s expects, level 1 with the reason for a user name, the LSP list and hover.
- Sizes (`scripts/perf-record.sh sizes`, record updated): `web/size/todomvc_tpl.wasm` 96,481 to 96,594 B (+113 B, the `html.Anim` flip spec); the other 11 sizes do not change.
- `tests/e2e/dev_web.mjs`: the expected `animate:flip` texts are the `html.Anim` ones. Open: `tests/parity/todos/todos_flip.txt` line 17 checks the `core.Anim` text on both TodoMVC apps; the template app now has the `keyframes` text (the other 55 parity scripts pass).

### boink check: definitions in type blocks (docs/BOINK_CONSOLIDATE.md L1b, docs/BOINK_WRITES.md 3.8, 3.9)

- `boink check app.roc` also reads the definitions in a type block (`Mod :: [].{ view = ... }` or `Mod := [...].{ ... }`, to `}` at column 0) of the app and of its local modules, as in `examples/biglist/BigList.roc`. Their scope labels, `.writes(...)` labels, lenses and handler writes get the place of each use and are checked by the rules of L1 and L2. Before, a definition in a type block was not read, so a definition that only it used had no place and gave `NOT CHECKED` notes.
- A use that names a definition in a type block: `name` in the same block (a definition of the block first, then one at the top level), `Mod.name` in the same file, and `Mod.name` from a file that imports `Mod` (the block with the name of the file; then the top level, as before). A type block inside a type block is not read.
- A definition in a type block ends at the next line at the indent of the block that starts a name, or at a line with a smaller indent.
- Examples: `examples/biglist/BigList.roc` has no notes now (the two handler writes of `row_view` are checked at the root and pass). No new error on `examples/**/*.roc` and `tests/e2e/*.roc`; `examples/promises.roc` and `examples/review.roc` keep their deliberate label errors.
- Tests: goldens `tests/boink/l3_type_block` (a view in the type block of a sibling module and in a type block of the app; passes, then roc checks it) and `tests/boink/err_l3_type_block` (`UNKNOWN LABEL` and `WRITE OUTSIDE SCOPE` in type blocks, exit 1); their `run.sh` copies every `.roc` of the case. A unit test in `labels.zig`. 8 mutants (type block detection, the lookup in a block, in a module block, in a block of the same file, the two end rules of a block definition, the block in the lookup, the close of a block), each killed by the error golden or the unit test.

### boink check: L3 lenses and handler writes (docs/BOINK_CONSOLIDATE.md L2, docs/BOINK_WRITES.md 3.9)

- `boink check app.roc` also reads two common shapes of hand-written L3, after the label check (L1) and before roc. Only `check` runs it; there is no new syntax, and boink makes no lenses or scopes for L3.
- Lenses: in `Lens.new(|m| m.a.b, |m, f| { ..m, a: { ..m.a, b: f(m.a.b) } })` the modifier must write only the getter's path and give `f` that path (`LENS MISMATCH`, an error at the field of the modifier). Forms read: the identity, `m.a.b`, nested updates, a whole new record (`{ page: f(m.page) }`). At each use of a lens at a view place (a definition `x = Lens.new(...)` used as an argument, or an inline `Lens.new`), the lens path must be under the label scope there, or under the `.writes(...)` of the handler call that holds it (`LENS OUTSIDE SCOPE`, `LENS OUTSIDE LABELS`). A use in a function body, or a part of `compose`, is not checked.
- Handler writes: in a handler call `on_x(..., |v, m| { ..m, f: ... }, ...)` (`on`, `on_*`, also `Html.` and `Dvui.`), every field that a record update of a parameter writes (`{ ..m, a: { ..m.a, b: x } }` writes `a.b`) must be under the handler's `.writes(...)` labels, or, with no labels, under the label scope around it (`WRITE OUTSIDE LABELS`, `WRITE OUTSIDE SCOPE`). In a pair scope, `local.x` and `shared.x` are `x` under that side.
- The part at a place is not known: a path passes when some path of the model ends with its field names and lies under a label. So a wrong write can pass, but there is no false error.
- `NOT CHECKED` notes: a lens of another form, a record update it cannot read, a scope it does not know, a written path that no model path ends with, and a whole value under labels of its parts (`{ ..m, rows: m.rows.map(...) }` with `.writes("rows[].n")`, 3.7). A handler that calls a function (`on_click(add)`) is not one of the shapes: no note.
- Examples: no new error on `examples/**/*.roc` and `tests/e2e/*.roc`. New notes: `examples/scopes.roc` 1 (`#all` writes `rows` with the label `rows[].n`), `examples/biglist/BigList.roc` 2 (its `row_view` has no use the check finds: `view` is in a type block), `examples/promises.roc` 2 and `examples/review.roc` 2 (lenses in the deliberately wrong scopes `x`, `y`, `ra`, `rb`).
- Tests: goldens `tests/boink/l3_lens`, `l3_writes`, `err_l3_lens`, `err_l3_lens_scope`, `err_l3_update`, `l3_shapes_not_checked`; unit tests in `labels.zig` (shapes that pass, nested updates and pair sides, mismatches, writes outside labels and scope, notes). 11 mutants, each killed by the unit tests.

### CI: the desktop steps within 600 s from a cold worktree (docs/BOINK_CONSOLIDATE.md CI2)

- `scripts/ci.sh`: a new first desktop step `desktop-host` (`scripts/desktop.sh host`: the patched Blitz sources and the cargo build of the host), so the test parts start with a built host. Before, the cold host build (about 2 min 12 s) ran inside a test part and could take it over the 600 s cap.
- `dev` moves from `desktop-test-2` to its own step `desktop-test-3`. The desktop steps are now `desktop-host`, `desktop-test-1` (`unit sched fiberpf scripted net real`), `desktop-test-2` (`ui sets allocs`) and `desktop-test-3` (`dev`); `ci.sh --list` names them.
- Measured in a fresh worktree with an empty cargo target dir, run in order: `desktop-host` 131 s, `desktop-test-1` 268 s (it still builds the Rust unit tests of the host and the scheduler), `desktop-test-2` 141 s (ui 111 of 111), `desktop-test-3` 129 s. All pass.

### CI: every step within 600 s (docs/BOINK_CONSOLIDATE.md CI1)

- `scripts/ci.sh`: `CI_TIMEOUT` (seconds per step) defaults to 600, the most one job may take on this machine (it was 1800). A larger value is clamped to 600 with a note; a value that is not a number of seconds exits 2. A step that needs longer is split into parts, as e2e-web-1 and e2e-web-2.
- The step `desktop-test` (`scripts/desktop.sh test`, 514 s, and more with a host rebuild) is now two steps: `desktop-test-1` runs the `desktop.sh` sub-commands `unit sched fiberpf scripted net real`, `desktop-test-2` runs `ui sets allocs dev`. A part runs every sub-command even after one fails, as `test` does. `ci.sh --list` names both.
- `scripts/desktop.sh unit` (new): the head of `test` (host build, the engine's Zig unit tests, the Rust unit tests of the host and the scheduler, the glue check, the M0 apps' headless scripts, the compiler-rt check). `test` calls it and then runs the rest as before; a failing build or unit test still stops the script (`set -e`).
- Goldens: `tests/parity/flip/flip_{reorder,leave,revive,reduce,remove}.expected`, exit line only: 5 more live blocks (`blocks 9` -> 14, `7` -> 12), the items `x1 x2 y1 y2 y3` of the batch part that 3533d86 added to `flip_desktop.roc`.
- Measured: `desktop-test-1` 131 s, `desktop-test-2` 242 s (ui 111 of 111).

### boink check: L3 labels against the model (docs/BOINK_CONSOLIDATE.md L1, docs/BOINK_WRITES.md 3.8)

- `boink check app.roc` reads the labels of hand-written L3 before it runs roc: each word of a `scope("...", view)` (`Html.scope`, `Dvui.scope`) and of a `.writes("...")` must name a path of the app's `Model`. A word that is not a path is an error at its place in the label (`UNKNOWN LABEL`, with "Did you mean" or the list of fields), and the check stops before roc (exit 1). A label that boink cannot read is a note (`NOT CHECKED`): under an opaque or nominal type, a tag union, a type variable or another leaf; not a string literal; in a scope it does not know; in a call of a function that makes a scope it does not follow; in a definition the P4 lexer cannot read. Only `check` runs it; `build`, `test` and `run` do not change.
- The rules follow `hostlib/engine/compile.zig`: `/x` from the root, `/` the root, any other word joined to each label of the scope around it (`[].n` with no dot) or kept when it names a scope label; pairs `a|b` with `@local` and `@shared`; `=x`; a list field names its items (`rows.n` is `rows[].n`); `switch` branches start at the root. The scope of a definition is the scope at each place that uses it (from `view`, through `each`, local modules, and `f = |x| scope("lit", x)` wrappers).
- `zig/boink/src/typewalk.zig` (new): the type walk of the script scan, shared by the language server and `boink check`. It reads aliases at column 0 and in type blocks (`Auth :: [].{ State : ... }`), package modules (`core.Mod`, the path from the app header), names exposed by an import, optional and default fields (`left ?: U64`, `port : U16 ?? 8080`), records on many lines with comments. `modelPaths` gives the flat path set; it is the one place to change for another source (for example `roc glue`).
- `zig/boink/src/labels.zig` (new): the label check, on the P4 lexer (`lex.zig`).
- Language server: field completion and definition use the shared walk. New: fields of a package module's type, of an alias in a type block, and of a type an import exposes; an optional field completes as `left` (it was `left ?`). The other lists do not change (tests/lsp unchanged).
- L3 examples: all check clean except `examples/promises.roc` (scopes `x`, `y`) and `examples/review.roc` (scopes `ra`, `rb`): both apps hold these wrong labels on purpose, as broken promises for the check host, so `boink check` of them now exits 1. `examples/stress.roc` has 2 notes (`.writes(labels)` in `button` and `edit_button`).
- Tests: goldens `tests/boink/err_l3_scope`, `err_l3_writes`, `l3_nested`, `l3_not_checked`; unit tests in `typewalk.zig` (TodoMVC paths, package modules, type blocks, exposed names, optional and default fields, leaves, lookup) and `labels.zig` (correct labels of every form, wrong labels with hints, notes, a local module's view).

### Web host: FLIP records the old places before the batch (docs/ANIMATION_DESIGN.md 8.6.1, 8.6.5; docs/ANIMATION_ENGINES.md 13.5)

- Fault: `platforms/web/www/runtime.js` recorded the old rects of a keyed list's items at that list's FLIP op. When an earlier op of the same batch changed the layout (an item of another list removed or inserted above), the old rects were already wrong: the items jumped part of the way at once and animated only the rest.
- Fix: `flipFirst`, a pre-pass over the batch's ops before its first op, records the rects of the marked siblings before the anchor of every FLIP op. The FLIP op records nothing. The pre-pass runs only after a template with `data-boink-animate` arrived. `skipOp` now also steps over TEMPLATE, CLONE and TEXT. The other FLIP rules do not change: a leaving item leaves the flow, REVIVE puts it back, reduced motion, the stop of a running FLIP.
- Contract (8.6.5): the record point is "before the batch", not "at the op". The desktop already records from a style pass before the batch's first op (8.6.6, 13.10).
- `tests/parity/engines/engines_glide.txt`, leave step: 20, 20, 30 px (was 10, 10, 20), 10 and 15 at 100 ms.
- Tests: new `tests/parity/flip/flip_batch.txt` (two keyed lists `#xlist` and `#ylist`: `#mix` removes `#x1` above `#ylist` and reverses `#ylist` in one update; `#unmix` inserts it again) with an additive part in `flip_web.roc` and `flip_desktop.roc`. The mutant "record at the op" fails `flip_batch` and `engines_glide`.
- `runtime.js`: 83,219 -> 84,098 (+879) B.
- Suites: `scripts/parity-web.sh` pass, 55 scripts (`flip_batch` and `engines_glide` among them); `zig build e2e-web-1`, `e2e-web-2` pass, 26 and 26.

### DVUI templates: counter and todos as `.boink` (docs/TEMPLATE_TARGETS.md T8, docs/dvui/TEMPLATES.md)

- `examples/dvui_tpl/counter` and `examples/dvui_tpl/todos`: the counter and the todo list of `examples/dvui` as `.boink` templates on the DVUI platform (`app.roc` with `view = Counter.view`, the template, a test script). The scripts have every step and expect of `tests/dvui/scripts/counter.txt` and `todos.txt`; the counter's tree dumps are the same. The templates use static words of typed props (`align="center"`, `weight="700"`, `wrap="words"`, `axis="y"`), `bind:value` on `text_input`, `bind:checked` on `checkbox`, `onsubmit|shape`, `{#each}` with `drop`, and the state prop `hover:bg`.
- Hole calls [measured]: the counter has 6 in its 6 events, as the `Dvui.roc` counter. The todo list has 131 in 19 events against 76 (typing 5 against 1, the theme button 9 against 2). DVUI lowers the template's `view`, which has no labels (decision D7), so every hole of a template reads all; `Dvui.scope` and `.writes` have no template form on DVUI.
- Build step and CI step `dvui-tpl` (`zig build dvui-tpl`, `scripts/ci.sh`): `boink build` of each app, the headless host, the script with `--boink-test` (60 s each).
- DVUI schema (`packages/dvui/boink.zon`): typed entries for `wrap`, `axis`, `text_align`, `cursor`, `fit`, `placement`, `layout` and `motion` with the new `Style.*_wire` encoders (`Style.wrap_wire`, ..., `Style.layout_engine_wire`, `Style.motion_wire`); `cursor={Pointer}` is now typed. The word lists stay; `layout` keeps `auto`, which the host accepts (`props.zig` `LayoutMode`). `tests/boink/target_dvui_typed` uses the 8 encoders and its scripted run checks each value.
- boink: `bind:value` on a DVUI element that has no bind entry printed `` `bind:value`: version 1 has . ``. Now: `` `bind:value`: `<label>` has no `bind:` entry in the dvui target. `bind:value` is on `<text_input>`, `<text_area>` and `<slider>`. `` (new case `tests/boink/err_target_bind`, gen unit test cases). HTML output does not change.
- Docs: `docs/dvui/TEMPLATES.md` (new: the app, the vocabulary, a `Dvui.roc` to template table, hole calls); the freeze note of `docs/dvui/README.md` allows templates through the schema.

### Animation engines E3: `html.Anim`, the CSS engine in Roc, and `core.AnimSpec` (docs/ANIMATION_ENGINES.md 13)

- `packages/core/AnimSpec.roc` (new, exposed by `core`): the spec text that every engine shares, Str only: `timing`, `tight`, `style` (declarations in the short form `name:value;...`), `frames` (a `@keyframes` body from `(t, text)` pairs), `sample` (26 samples of `css(t, u)`), `num`, `encode`, `decode`, `always`, `global`.
- `packages/html/Anim.roc` (new, exposed by `html` as `Anim`): the CSS engine with its own nominal type `Anim`, distinct from `core.Anim`. Generic calls: `between({ closed, open })` (exact, 1 or 2 frames), `keyframes({ frames : List((Dec, Str)) })` (exact, `t` from 0 to 1), `move({ css : (Dec, Dec, Delta -> Str) })` (a user `animate:` function with the symbolic delta, 26 samples), `move_between({ closed : Delta -> Str })` (exact), `measured("height")` (`var(--boink-m-height)`), `delta` (`d.dx` is `var(--boink-dx)`, also `dy`, `sx`, `sy`). `fade`, `fly`, `slide`, `scale`, `blur` and `flip` are a few lines each on `between` and `move_between`, with the option records and defaults of `core.Anim`; all are exact (2 keyframes, the effect easing). `custom` (26 samples, the text of `core.Anim.custom`), `css`, `always`, `global`, `text`, `transition`, `intro`, `outro`, `animate` as in `core.Anim`.
- No app changes yet (step E6): `core.Anim` and `Html.transition`, `intro`, `outro`, `animate` are as before. An app that imports both engines names one with `as`: `import html.Anim as CssAnim`.
- Spec sizes (default options): `fade` 39 to 67 B, `fly` 77 to 117 B, `slide` 68 to 538 B, `scale` 79 to 107 B, `blur` 79 to 105 B, `flip` 60 to 172 B (once per template). Release wasm of the engines parity app: 86,533 B on `core.Anim`, 88,924 B on `html.Anim` (+2.8 %; gzip +489 B).
- Tests: Roc expects for every built-in, the generic calls and the attach functions (`packages/html/Anim.roc`) and for the encoding, frames, samples and token order (`packages/core/AnimSpec.roc`). New parity directory `tests/parity/engines/` (`engines_web.roc`, the desktop draft `engines_desktop.roc`), run by `scripts/parity-web.sh` (`PARITY_ENGINES_DIR` overrides it): 11 copies of the `builtin_*` and `flip_*` scripts with their expected values, and 2 new scripts for a user transition on `keyframes` (`engines_user`) and a user `animate:` function on `move` (`engines_glide`). `tests/parity/engines/types/good.roc` and `bad.roc`: `roc check` shows that `html.Anim` and `core.Anim` do not mix (3 type mismatches in `bad.roc`).

### boink targets: typed attribute values and allowed words (docs/TEMPLATE_TARGETS.md T7, docs/BOINK_SCHEMA.md 18)

- Schema field `typed` (A+): an entry gives an attribute a hole pattern `value` (a Roc expression with one `{value}`, the same form as the `hole` directives) and the `module` to import, and a list of allowed static `words`. A pass prefix takes its arg's entry (`hover:bg`). No new gen form.
- DVUI schema (`packages/dvui/boink.zon`): `width={Fill}` lowers to `Style.size_wire(Fill)`, so `roc check` types the value at its `.boink` line (`width={320}`: a type mismatch at the value). Encoders: `width`, `height` (`Style.size_wire`), `pad` (`Style.edges_wire`), `align`, `align_self` (`Style.align_wire`), `justify` (`Style.justify_wire`), `weight` (`Style.weight_wire`), `bg`, `fg` (`Color.to_wire`), `gap`, `radius`, `font_size`, `min_width`, `max_width`, `min_height`, `max_height`, `transition`, `indent` (`U32`), `opacity` (`U8`), `tab_index` (`U16`), `open`, `branch` (`Bool`, `"true"`/`"false"`). The generated module imports `dvui.Style` and `dvui.Color` when it uses them: a DVUI app with typed holes needs the package alias `dvui`.
- Allowed words: a static value that the DVUI host does not parse is a boink error at the value (`UNKNOWN VALUE`): `` `weight="bold"`: the dvui target has no `weight` value `bold`. The values are `400` and `700`. Or a typed value in braces: ... ``; a near word gets "Did you mean `center`?". Words for `align`, `align_self`, `justify`, `weight`, `wrap`, `axis`, `text_align`, `cursor`, `fit`, `motion`, `placement`, `layout`, `open`, `branch` (from `platforms/dvui/host/props.zig`).
- Language server: in a quoted value, completion of the attribute's allowed words (detail: the value type). The server uses the HTML schema until T9; HTML has no `typed` entry, so its lists do not change.
- `packages/dvui`: no change to the Roc code or its exports; `Style` and `Color` are exported and the encoders are their methods.
- HTML: no `typed` entry; the generated code does not change.
- Tests: new cases `tests/boink/check_map_typed` (two wrong typed values, reported by `boink check` at `Sheet.boink:8:17` and `9:21`), `tests/boink/err_target_word` (`weight="bold"`, `justify="evently"`), `tests/boink/target_dvui_typed` (every encoder, `roc check`, and the scripted DVUI run `typed.txt`: the host parses each value); unit tests: gen "typed attributes (T7)" (the hole, its import, its map entry, the word messages) and lsp_analyze "the allowed words of a typed attribute (T7)".

### Animation engines E2: the generic `keyframes` kind on the desktop (docs/ANIMATION_ENGINES.md 12.3; docs/gpu/blitz-design.md 12, "E2: generic kinds")

- Desktop host (`platforms/desktop/host/src/motion.rs`, `blitzview.rs`): the wire kind `keyframes` next to the old kinds (they stay and play as before). On `data-boink-t`, `-in` and `-out` it has the rules of `custom`: the decoded `frames` body is the intro rule, the outro rule has each `P%` at `(100 - P)%`. Each `var(--boink-m-PROP)` of the frames gets an inline `--boink-m-PROP` with the computed PROP, measured after the element's old motion stopped.
- On `data-boink-animate`, `keyframes` is a FLIP play with its intro rule: inline `--boink-dx`, `--boink-dy` (`Npx`), `--boink-sx`, `--boink-sy` (old size / new size, 1 when the new size is 0), an inline `animation` (fill `backwards`) with `animation-composition: add`, so the delta is added to the element's own transform. It also plays when only the size changed. The stop and exact-end rules of `flip` (docs/ANIMATION_DESIGN.md 8.6.6) apply. A built-in and a `keyframes` FLIP on one element play at the same time (one inline `animation` list). Any other kind on `data-boink-animate` plays as `flip`, as before.
- One registration per distinct `keyframes` spec text, also on `data-boink-animate` (`motion::specs_in` reads `data-boink-animate` now; a `flip` spec there is not a built-in and does not count).
- Stylo patch 0010 (`platforms/desktop/patches/stylo/README.md`): Servo took a running CSS animation's own current value as its underlying value when the element's `animation` list changed (a second animation started), so its implicit keyframes and an `add` composite held that value. The underlying values now come from the style without the CSS Animations level.
- Tests: the six `tests/parity/builtin/builtin_gen*` scripts run in `scripts/desktop.sh ui` with desktop `.expected` files and the web's values; unit tests `keyframes_kind` (`motion.rs`) and `keyframes_flip_adds_and_scales` (`blitzview.rs`).
- E3 on the desktop (docs/ANIMATION_ENGINES.md 13.8, 13.10): `tests/parity/engines/engines_desktop.roc` and the 13 `engines_*` scripts run in `scripts/desktop.sh ui` with the web's values; no more host code. `parity/flip/flip_batch` (old rects recorded before the batch, as on the web since 3533d86) runs there too and passes with no host change.
- Harness (`uiscript.rs`): `expect css` also accepts a value whose numbers match at 6 significant digits, as a browser serializes them (Stylo writes `-14.999999` for the web's `-15` between two sampled keyframes).

### Animation engines E1: the generic `keyframes` kind on the web (docs/ANIMATION_ENGINES.md 3.1, 12)

- Web host (`platforms/web/www/runtime.js`): a new wire kind `keyframes duration=D delay=D easing=E frames=F [always] [global]`, next to the old kinds (they stay and play as before). On `data-boink-t`, `-in` and `-out` it plays the decoded `@keyframes` body `F` as `custom` does: the intro as given, the outro played back. A frame value `var(--boink-m-PROP)` gets the element's computed PROP before the play.
- On `data-boink-animate`, `keyframes` is a FLIP play: the host puts `--boink-dx`, `--boink-dy` (`Npx`) and `--boink-sx`, `--boink-sy` (old size / new size) in the frames and plays them once (`composite: add`, `fill: backwards`). It plays on a move or on a change of size. Any other kind on `data-boink-animate` plays as `flip`, as before.
- The generic machinery applies to `keyframes` as to the built-ins: one parse per spec text when its template arrives (`app.keyframes()`, now also for a `keyframes` spec on `data-boink-animate`), revival at the current progress, reduced motion and `always`, `global`, the end check, a leaving FLIP item leaves the flow at its place.
- Tests: `tests/parity/builtin/` has the part `#gen` (`#toggle4`; the same part in `builtin_desktop.roc`) with a `keyframes` fade, a measured `keyframes` slide and a `keyframes` FLIP as literal spec text, and 6 scripts `builtin_gen*` that hold them to the values of the old `fade`, `slide` and `flip` at fixed times (`builtin_motion`, `builtin_revive`, `builtin_reduce`, `flip_reorder`, `flip_leave`, `flip_revive`). The desktop runs them at step E2.
- `runtime.js`: 81,629 B to 83,219 B (source).

### boink targets: target selection and the DVUI schema (docs/TEMPLATE_TARGETS.md T6, docs/BOINK_SCHEMA.md 17)

- Target selection (decision D6): boink picks the frontend schema from the platform line of the app. `boink check|build|test|run` read the app's `.roc` file; `boink gen|emit|explain` read `app.roc` in the template's directory, else in the nearest parent directory that has one (up to a directory with `.git`). A platform file in `platforms/dvui` gives the `dvui` schema; `platforms/web` and `platforms/desktop` give `html`; anything else (no app, a test platform, a bundle URL named by its hash) gives `html`. `--target=<name>` overrides it (`html`, `dvui`). For check, build, test and run, a `--target=` value that is not a boink target goes to roc as before (`--target=x64glibc`).
- Schema API for the language server (T9): `schema.forFile`, `schema.forApp`, `schema.forPlatform`, `schema.named`, `schema.targets`. `schema.current` is gone. The server still uses the HTML schema.
- DVUI schema `packages/dvui/boink.zon` (new; build.zig module `dvui_boink`): a closed vocabulary of 49 elements and 75 attributes (the tags and props of the DVUI host), 13 events, `View.node` as the element call (no `tbody` rule), `value` and `selected` as live values (hole kind 12, `boink_str`; `selected` was a flag), `checked` and `disabled` as flags, a `bind:` entry per element (`bind:value` on `slider` sends `change` and writes `F64.from_str(event) ?? 0`; `bind:selected` on `select`, `radio_group`, `tabs`), `class:`, the state prop prefixes `hover:`, `pressed:`, `focused:`, `disabled:`, and `<boink:window event="files|scheme|focus|appearance|quit">`. No `style:`, void or raw elements.
- Schema format: new fields `releases`, `builder` (`.call`, `.rows`: the `tbody` rule of `View.el` is now HTML data), `closed`, `elements`, `attributes`; `platforms` holds directories (`platforms/web`). The HTML schema stays open.
- Templates: `_` is a tag character for every schema (`<text_input/>`, `<menu_item>`; before, the tag stopped at `_`). In a closed schema, an unknown element, attribute or `on<event>` is a boink error at its place (`UNKNOWN ELEMENT`, `UNKNOWN ATTRIBUTE`, `UNKNOWN EVENT`), with the nearest known name as a hint: `` `<colum>`: the dvui target has no element `colum`. Did you mean `<column>`? ``.
- Tests: goldens `tests/boink/target_dvui` (the T2 form of `experiments/boink-targets/dvui-counter`, now made by boink: 2 holes where the hand-edited module has 3, because `selected={pick}` and `{pick}` have the same code; `--target` both ways; `roc check`; the scripted DVUI run `form.txt`) and `tests/boink/err_target_prop`; unit tests for the target rule, the DVUI schema, the closed vocabulary, `_` in tags (parser and language server). HTML: the generated files of every template in `tests/` and `examples/` are byte-identical.
- Scripts that build boink with `zig build-exe` need the new module: `--dep dvui_boink -Mdvui_boink=packages/dvui/boink.zon` (done in `scripts/dev-desktop.sh` and `zig/boink/build.zig`).

### `boink dev` level 2 with static directives (docs/TEMPLATES_DESIGN.md 12.1)

- Fix: `boink dev` could not swap the markup of a template with a static directive (`animate:`, `transition:`, `in:`, `out:`). The op list has `boink_static_spec(Anim.animate(...))`, which Roc computes when the view is built. `markup.zig` read only record ops, so its base spec had no op for the directive and did not fit the build: the host said "markup N does not fit this build" and the view stayed.
- `zig/boink/src/markup.zig`: `foldStatic` computes the op (`c: 10`, the `data-boink-*` name, the spec text) as `packages/core/Anim.roc` does, for the calls gen writes with literal options (`css`, `fade`, `fly`, `slide`, `scale`, `blur`, `flip`, `.always()`, `.global()`, U64, Dec, string and `X`/`Y` options). Then an edit of the markup or of the directive's value is level 2. A value that boink cannot compute (a `<script>` name, `Anim.custom`) gives level 1 for each edit of that template, with the reason in the terminal. No change to gen, to the engine or to the hosts; the generated code and the release builds do not change.
- Tests: markup unit tests "split, compare: a static directive ..." and "foldStatic: Anim.roc's own expects" (each `expect Anim.<x>.text() == "..."` of `Anim.roc` must fold to the same text, so the two cannot drift). `scripts/dev-web.sh` puts `animate:flip` on the todo item of its TodoMVC template copy; `tests/e2e/dev_web.mjs` edits its value (`{{ duration: 123, easing: "linear" }}`) and checks the new `data-boink-animate` on the items with no build. `scripts/dev-desktop.sh` does the same in its step 2 (`expect attr`).

### `class:` as a schema entry, the `bind:` table as data (docs/BOINK_SCHEMA.md 16)

- Rule: for each directive, the cleaner implementation. A schema entry when the lowering is data; built-in code when a data form would be forced. `class:`, `style:` and the animation directives are schema entries; `bind:` and `on<event>` are built-in forms, and the `bind:` table is schema data.
- Schema (`zig/boink/src/schema.zig`): the `hole` form has the fields `name` (default `{arg}`), `value` (a Roc expression with `{value}`, default `boink_str({value})`) and `join`. The form `class_join`, `Directive.wrap`, `Directive.attr` and `Schema.classJoin` are gone. A `bind` entry has `tag` (an entry for one element wins over the entry for any element), `value` (the hole's Roc expression) and `decode` (the written value, a Roc expression of the event text `{ev}`); `Payload` is gone. `bindOf` takes the tag.
- HTML schema (`packages/html/boink.zon`): `class:` is `.{ .form = .hole, .hole = 11, .name = "class", .value = "if ({value}) \"{arg}\" else \"\"", .join = true }`; `style:` is `.{ .form = .hole, .hole = 14 }`; `bind:checked` has `.value = "boink_flag({value})"` and `.decode = "{ev} == \"true\""`.
- gen (`zig/boink/src/gen.zig`): three directive forms (`hole`, `bind`, `static`), no directive name. `joinHole` makes one hole of the parts of any `join` entry and the plain attribute of the same name. The `bind:` write is the entry's `decode`. The generated helpers that a schema pattern names are emitted.
- DVUI (T6, not done here): `bind:selected` (kind 12, `change`, `boink_str`) and `bind:value` on `slider` (`change`, `F64.from_str({ev}) ?? 0`) are data. The gen unit test "bind and hole entries (16)" compiles them.
- Messages: `class:x` without a value: "`class:x` needs an expression in braces: `class:name={cond}`." (was "needs a condition"); a `bind:` name that the element does not have lists the names of that element.
- Language server: one `bind:` completion item per name (a name with an entry per tag is one item). The completion lists do not change.
- Output: the generated `.roc`, `.roc.map` and explain files of every template in `tests/` and `examples/` are byte-identical; no golden changes. Gates: `boink-test`, `boink-lsp-test`, `test`, `e2e-templates`, `e2e-web-1`, `e2e-web-2`, `l3-sets`, `parity-web`, `desktop-test` pass; 7 mutants killed.
- Size: the 78 release apps are byte-identical.

### Motion in packages/ui and the todos (docs/ANIMATION_DESIGN.md A10)

- `packages/ui`: the select's list, the menu's list, the dialog and its dimmed backdrop enter and leave with `Html.transition(Anim.css({}))`. `Ui.css` has the rules that the Tailwind classes `transition data-closed:opacity-0 data-closed:scale-95 data-enter:ease-out data-leave:ease-in motion-reduce:transition-none` give (Headless UI v2's phase attributes). A closed popup or dialog stays, inert, until its fade ended; opened again during its fade, it comes back from where it is. Restyle the motion with the new `--ui-in` (150 ms), `--ui-out` (100 ms), `--ui-ease-in` (`ease-out`) and `--ui-ease-out` (`ease-in`) properties. Under reduced motion there is no transition. The API of the components does not change.
- `packages/ui`: new toasts (Headless UI's notification): `Ui.Toasts`, `Ui.toasts_state`, `Ui.toast(state, message)`, `Ui.toast_drop(state)` (the oldest goes; call it from `Html.every` for toasts that close after a time) and the view `Ui.toasts(id, lens)`, a `role=status` live region in the bottom right corner. A toast fades in and moves up 8 px, and fades out when its close button removes it.
- Examples: `examples/widgets` shows a toast when the menu's Save is chosen. The L3 todos (`examples/todomvc/app.roc` on the web, `examples/desktop/todos.roc` on the desktop) have `Html.animate(Anim.flip({}))` on each todo: a remove slides the todos after it to their places. The TodoMVC template does not get `animate:flip`, because a level-2 markup swap of `boink dev` does not accept a template with a static directive (see the A10 notes).
- Tests: `tests/parity/ui/` (`ui_popups`, `ui_dialog`, `ui_toast`, `ui_reduce`: values at fixed times, the same on both hosts) and `tests/parity/todos/todos_flip.txt` (web) in `scripts/parity-web.sh`; `tests/desktop/m3/todos-flip.txt` (desktop); `tests/e2e/parity.mjs` steps `type SEL "text"` and `key K`; Roc expects in `Ui.roc` (toasts, the transition marks). The m5 keyboard scripts run under `motion reduce`; `ui-look` and `m3/todos` take their goldens after `advance`, and the pictures are the same as before. Expected outputs have one more op where a popup opens (INTRO), a closed popup is removed (REMOVE after its outro) or a todo is added or removed (FLIP); the three widgets rect goldens have one more line, the empty toast region.
- Sizes (release wasm, `-Dboink-release`, base and change both at 7bd2e80): 77 of 79 files byte-identical, the release host too; `todomvc` 160,994 -> 161,248 B (+254), `widgets` 483,441 -> 500,440 B (+16,999: the toasts and their CSS).

### compiler-rt in the web host (docs/BOINK_CONSOLIDATE.md H0b), and api-check copies imported files

- Web host (`build.zig`): each web host object (check, release, nosets-release, dev) has compiler-rt in it (`bundle_compiler_rt`). Before, host code with a `u128` multiply (for example `std.StringHashMap`, Wyhash) made the app import `__multi3`; the Roc link does not add compiler-rt and `runtime.js` does not give it, so the app did not start ("boink: no import __multi3"). The final link keeps only the compiler-rt functions that the app calls.
- Check (`scripts/e2e-web.sh`, so `e2e-web`, `e2e-web-1` and `e2e-web-2`): before the browser tests, each web host object must import no `__` symbol except the linker's and must define `__multi3`; each app in `build/<opt>/` must import only the names that `runtime.js`'s `imports()` gives.
- `scripts/api-check.sh`: an example's file imports (`import "assets/dot.png" as ...`) are copied with it, at the same relative path. Before, `examples/dvui/widgets.roc` failed with "file not found", which the script reported as a breaking change.
- Size:

| Item | Change |
|---|---|
| Joy and calculator release apps (38) | byte-identical |
| Boink release apps (40) | same size, or 1 B smaller (edits, jsbench, jsbench_tpl, stress, stress_tpl); the order of some host data items changes |
| Web host objects (not shipped) | release 108,783 to 327,470 B |
| `runtime.js` | no change |

### The frame clock on the desktop (docs/ANIMATION_DESIGN.md A9, desktop half)

- Desktop host (`platforms/desktop/host/src/view.rs`, `ui.rs`, `window.rs`): the sub kind `frame` (`Html.on_frame`, `<boink:frame>`). While a frame subscription is mounted, the window draws at the frame rate. After each frame, each subscription fires once in SUB order with the host clock in ms. One that a fire or an event mounts waits for the next frame. An UNSUB stops it at once, also one in the update of its own fire. With none mounted the loop is idle again. No engine, adapter or ABI change.
- Harness (`uiscript.rs`): `advance MS` is one frame (the subscriptions fire with the virtual time); `until` moves in frames of 16 ms while one is mounted, as the web runner does; `expect animating` is also true while one is mounted; new steps `expect calls N` (hole calls of the last update) and `expect frames N`.
- Tests: `tests/parity/frame/` runs on the desktop with the web's values (`scripts/desktop.sh ui parity/frame/frame_tween`, `_stop`, `_spring`); `queue/frames` (order, an UNSUB from an earlier fire of the same frame, a mount by a fire); unit test `frame_order_and_mount_frame`; the window check `frame_window_check` (`tests/desktop/queue/frame.roc`: frames while the subscription is mounted, idle after it). See docs/gpu/blitz-design.md 12, "A9: frame subscriptions".

### Values that move and the frame clock (docs/ANIMATION_DESIGN.md A9, shared part)

- Core: `Motion` (`packages/core/Motion.roc`), a value held in the model: `Motion.tween({ value, duration, easing })` (the `svelte/easing` curves) and `Motion.spring({ value, stiffness, damping, precision })` (the exact solution of a damped spring). `to(x)`, `set(x)`, `step(t)`, `moving()`, `value()`, `target()`, `velocity()`. It is deterministic in the time `t`: the first `step` after `to` is the start, and a new target mid-way starts from the value it has (a spring keeps its velocity).
- L3: `Html.on_frame : (F64, s -> s) -> View(s)`, the frame subscription (kind `frame`): the handler runs once on each frame while the node is mounted, with the frame time in ms. Mount it in `Html.show(|m| m.bar.moving(), ...)` so the host is idle when the value settled, and in `Html.scope("bar", ...)` so a frame calls only the holes that read `bar`.
- `.boink`: `{#if bar.moving()}<boink:frame on={bar = bar.step(event)} />{/if}`, where `event` is an `F64`. The schema entry is data (`packages/html/boink.zon`): the new `Sub` fields `value` (`F64.from_str({ev}) ?? 0`) and `value_type` give the handler's `event` and its type in completion and hover. `<` now lists `boink:frame` after `boink:media`.
- Web: `runtime.js` runs the subscription on `requestAnimationFrame` (`String(t)` of the rAF time stamp) and cancels the pending frame at its UNSUB. No engine, host wasm or op change.
- Tests: Motion expects (values at fixed times, settling, retarget, springs, easings); `Html.on_frame` expects; the golden `tests/boink/frame` with its L3 twin; gen, schema and language server unit tests; the parity scripts `tests/parity/frame/frame_tween.txt`, `frame_stop.txt`, `frame_spring.txt` (web; the desktop app `frame_desktop.roc` is a draft). `tests/e2e/parity.mjs` drives `requestAnimationFrame` from its virtual clock and has the new steps `expect calls N` and `expect frames N`; `scripts/parity-web.sh` runs the frame scripts (`PARITY_FRAME_DIR`).
- Size: the 78 release apps and the web release host are byte-identical (the code of `Motion` and `on_frame` is only in apps that use it); `runtime.js` source 81,025 -> 81,629 B (+604).

### FLIP of keyed list items on the desktop (docs/ANIMATION_DESIGN.md A8 = docs/BOINK_SCHEMA.md D5, desktop half)

- Desktop adapter (`platforms/desktop/engine`): the engine hook `flip(anchor)` sends the op `FLIP(15) anchor`, so the desktop gets FLIP from the shared engine.
- Desktop host (`platforms/desktop/host/src/blitzview.rs`, `motion.rs`, `engine.rs`): at a FLIP op the host keeps the places of the `data-boink-animate` items before the anchor (from a style pass before the batch, with a running FLIP's translate). After the batch, before the transitions of A4: a leaving item leaves the flow at its place (inline `position: absolute`, its width, height, `left`, `top`; a revival takes them away); each item that moved slides from its old place with an inline translate and a `transform` transition. A FLIP that is stopped by a new one, or that ends on the host clock, is cancelled with `transition: none`. Under reduced motion the items move at once, unless `always`. No attribute changes, so the render law does not see it.
- Tests: `tests/parity/flip/` runs on the desktop with the web's values (`scripts/desktop.sh ui parity/flip/flip_reorder`, `_leave`, `_revive`, `_reduce`, `_remove`); unit tests `flip_spec` and `flip_reads_places_after_the_batch_before`. See docs/gpu/blitz-design.md 12, "D5: FLIP".
- Deviations: an item with a transform of its own slides to it from the translate (the web adds the translate to it); the desktop FLIP fires `transitionrun`, `transitionstart` and `transitioncancel` at the item. No Blitz or Stylo patch.

### FLIP of keyed list items: `animate:flip` (docs/ANIMATION_DESIGN.md A8 = docs/BOINK_SCHEMA.md D5, shared part)

- Core (`packages/core/Anim.roc`): `Anim.flip({ duration, delay, easing })` (defaults 400 ms, 0, cubic out) and `Anim.animate(anim)`, the static attribute `data-boink-animate`. Put it on the root element of a keyed `each` item: `el("li", [Html.animate(Anim.flip({})), ...], ...)`. `Html.animate` is an alias. `.always()` makes it play under reduced motion.
- Engine (`hostlib/engine`): optional host hook `flip(anchor)`. Before an each whose item template has the mark inserts, removes or moves items (a reconcile, an edit report other than `update`, a drop-self handler), the host gets the each's anchor node. Hole updates and the first mount send nothing. A host without the hook gets the same ops as before (DVUI, and the desktop until its half is built).
- Web: op `FLIP(15) anchor`. `runtime.js` reads the places of the marked items before the anchor, applies the ops, then plays each moved item from its old place to its new one (a translate added to its own transform). A leaving item (an outro) leaves the flow at its place, so the others move at once; a revived one goes back into the flow and slides to its new place. Under reduced motion the items move at once, unless `always`.
- Boink: the directive `animate:flip`, `animate:flip|always`, `animate:flip={{ duration: 200 }}` (a core schema entry with `place = each_item_root`). It is allowed only on the root element of a keyed `{#each}` item; anywhere else it is the error `PLACE`. The language server offers `animate:` only there.
- Tests: 5 engine tests (`hostlib/engine/engine_anim_test.zig`); Roc expects; goldens `tests/boink/anim_flip` and `tests/boink/err_animate_place`; `tests/boink/err_directive_unknown/messages.txt` (the list now has `animate:`); the parity scripts `tests/parity/flip/` (5 scripts) (web; `flip_desktop.roc` is the desktop draft) in `scripts/parity-web.sh`; `tests/e2e/parity.mjs` step `expect rect`.
- Sizes: the web release host grows by 387 to 390 B per app (+422 B of code); `runtime.js` 76,792 -> 81,025 B (source).
- The desktop half is in the entry above (d953443; contract in docs/ANIMATION_DESIGN.md 8.6.5 and 8.6.6).

### Custom transitions, `|always` and `linear()` easings (docs/ANIMATION_DESIGN.md 8.5.7, docs/BOINK_SCHEMA.md D4b)

- Core (`packages/core/Anim.roc`): `Anim.custom({ duration, delay, easing, css })` makes your own transition. `css(t, u)` gives the style at `t` (0 is the closed state, 1 the open state; `u = 1 - t`), for example `Anim.custom({ duration: 300, css: |t, _u| "transform: scale(${t.to_str()})" })`. Roc calls it 26 times when the view is built, and the spec carries the keyframes. There is no Roc call at run time.
- Core: every value of a spec is percent-encoded (a space is `%20`, a `%` is `%25`). So an easing can be `linear(0, 0.25 50%, 1)` for every kind. The specs of D4 do not change.
- Boink: the modifier `|always` on `transition:`, `in:` and `out:` (`in:fade|always` is `Anim.intro(Anim.fade({}).always())`). `|always|global` and `|global|always` give the same spec. The kind `custom` is in the completion list: `in:custom={spin}` (with `spin : Anim.Custom` in the `<script>`) or `out:custom={{ css: |t, u| ... }}`. No change to boink itself.
- Web (`runtime.js`): decodes every spec value; plays `custom` with the same rules as the built-ins (parsed once, restart at the current progress, instant under reduced motion unless `always`). The outro plays the keyframes back.
- Tests: Roc expects for the encoding, `custom` and the order of `always` and `global`; golden `tests/boink/anim_always`; `tests/boink/err_directive_mod/messages.txt` (the modifier list now has `|always`); `tests/parity/builtin/` scripts `builtin_custom`, `builtin_custom_revive`, `builtin_always`.
- The desktop half is in its own entry (956e9a0; docs/ANIMATION_DESIGN.md 8.5.5, 8.5.7.3 and 8.5.8). The language server lists were updated in the same commit.

### Built-in transition kinds on the desktop (docs/ANIMATION_DESIGN.md A7 = D4 and D4b, desktop half)

- Desktop host (`platforms/desktop/host/src/motion.rs`, `blitzview.rs`): `fade`, `fly`, `slide`, `scale` and `blur` play on the desktop. A spec is parsed once, when its template arrives (or at its first play for a spec from an attribute hole). Its two `@keyframes` rules (intro from the closed state, outro to it) go into one host `<style>` element in the `<head>` of each window document. The element gets an inline `animation` after the batch, with no phase attributes. `slide` measures its open size and gives it to its rule as custom properties. An element shown again during its outro (or hidden during its intro) starts the other side at the progress it had reached (a negative delay). Under reduced motion a built-in is instant unless it has `always`. An intro that ended loses its inline animation, so no fill stays. No engine, op or ABI change.
- D4b on the desktop: every spec value is decoded (`%XX`); `Anim.custom` plays its `frames` as the intro's `@keyframes` and, for the outro, the same frames at `(100 - P)%`; a `linear()` easing with percentage stops works (Stylo takes it).
- Harness: step `expect keyframes N` (the built-in specs registered, as the web's `app.keyframes()`).
- Stylo patch 0009 (`platforms/desktop/patches/stylo/`): animation and transition durations and delays are read at the time the style gave (`200ms` is 0.2 s, not the f32 0.2000000029 s), so a transition or animation ends at its end time, as on the web.
- Tests: `tests/parity/builtin/` runs on the desktop with the web's values (`scripts/desktop.sh ui parity/builtin/builtin_motion`, `_revive`, `_reduce`, `_once`, `_custom`, `_custom_revive`, `_always`); unit tests of the spec parser, the decoding, the `custom` rules, the registration at TEMPLATE and mixed kinds. See docs/gpu/blitz-design.md 12, "D4: built-in kinds".

### Built-in transition kinds (docs/ANIMATION_DESIGN.md A7 = docs/BOINK_SCHEMA.md D4, shared part)

- Core (`packages/core/Anim.roc`): the kinds `Anim.fade`, `Anim.fly`, `Anim.slide`, `Anim.scale` and `Anim.blur`. Each takes an options record whose fields all have a default (Svelte's), so `Anim.fade({})` and `Anim.fly({ y: 20, duration: 300 })` both work. Common fields: `duration`, `delay` (ms) and `easing` (a CSS easing). `Anim.always` makes a built-in play under reduced motion too.
- Boink: `in:fade`, `out:slide`, `transition:fly|global={{ y: 20 }}` work with no change to boink (only new entries in the `anim` arg set of `packages/core/boink.zon`, for completion and hover). A wrong option type is a `roc check` error at the `.boink` line.
- Web (`runtime.js`): a built-in element plays a web animation from its closed state to its own style (intro) and back (outro), `fill: both`, with no phase attributes. A spec is parsed once, when its template arrives (`app.keyframes()` counts them). An element shown again while its outro runs (or hidden during its intro) starts the other side at the progress it had reached. Under `prefers-reduced-motion: reduce` a built-in is instant unless it has `always`. A kind the runtime does not know plays as `css`.
- Tests: `tests/parity/builtin/` (the same app for both hosts; values at fixed times, revival, reduced motion, the registration counter) in `scripts/parity-web.sh`; `tests/boink/check_map_builtin`; Roc expects for each kind's spec; `parity.mjs` step `expect keyframes N`.
- Not built in this step: `Anim.custom` and the `.boink` modifier `|always` (both came in D4b); the desktop half (in its own entry, 956e9a0).

- `boink check`: a `roc check` error in a static directive value (D3) is shown one time, not two times. The call is in the view and in the op list, so roc gave two equal reports at one `.boink` place. `translate` (`zig/boink/src/main.zig`) now drops a report block equal to an earlier one (`dedupe`) and writes the summary count again at the same width (`recount`). Reports with different text at one place stay. Golden `tests/boink/check_map_anim/report.txt`: 2 blocks, `2 errors` (was 4). See docs/BOINK_SCHEMA.md 13.2.
- Language server unit test "static directives (D3)" (`zig/boink/src/lsp_analyze.zig`): the kinds after `out:c` are checked by label (`out:css` is in the list, `out:nope` is not, each label starts with `out:`), not by an exact count, so new kinds in `packages/core/boink.zon` do not break it.
- Golden `tests/boink/check_map_builtin/report.txt` made again with the dedupe: 1 block and `1 error` (was 2).

### boink: raw `<style>` and `<script>` contents (docs/BOINK_SCHEMA.md 13)

- Fix: the contents of a `<style>` are raw text, as in HTML. Before, boink read `{ }` in CSS as holes, and the Roc compiler then stopped with a segfault.
- New schema field `raw_content` in `packages/html/boink.zon`: `style` and `script`. The parser and gen read it from the schema (`Schema.isRawContent`); no element name is in their code. The field `raw_text` (`pre`, `textarea`, white space kept) does not change.
- The parser takes the contents up to `</style>` as one text node: a `{`, `<` or `</styles>` inside is text. gen gives it as static text, verbatim (no entity decode, no white-space collapse).
- A `<script>` in an element with no `lang="roc"` is a raw-content element. A top-level `<script>` is the Roc script, as before.
- Language server: no completion inside a raw-content element.
- Golden: `tests/boink/raw_content` (a `<style>` with CSS braces, `>`, `{name}`, `&amp;`, `$` and `<b>`; a `<script type="module">`; an empty `<style>`), with `roc check` and `roc test` (the HTML of `TestHost`, the op list equals `Template.lower`).
- No change for other templates: their emit, explain, gen `.roc` and `.roc.map` are byte-identical to `c03351d`.
- Not done: the duplicate `boink check` report of a directive value (BOINK_SCHEMA 12.3). The fix is a dedupe in `zig/boink/src/main.zig` `translate`, outside the edit list of this step (13.2).

### Nested leaves on the web (docs/ANIMATION_DESIGN.md A5, web follow-up)

- Web (`platforms/web/www/runtime.js`): an item that leaves inside a `show` part that leaves and comes back keeps its own leave. A node keeps one leave record per leave, and a REVIVE removes only its own record (the node stays inert while another leave marks it). A LEAVE does not play an element that is already in another leave, so the part's REVIVE does not reverse the item's fade. This matches the desktop fix of 1e47e3b.
- A LEAVE and its REVIVE in one batch of ops (two task writes in one turn) end with no `boink_left` and no inert node (tested; no change necessary).
- Tests: the parity scripts `nest_tops.txt` with the apps `nest_web.roc` and `nest_desktop.roc` (5 cases, the values of `tests/desktop/queue/nest.txt`); `scripts/parity-web.sh` runs them (`tests/parity/nest`, override `PARITY_NEST_DIR`); `tests/e2e/parity.mjs` has the step `wait N` (real time, then the animation clock), as the desktop harness.
- `runtime.js` grows by 863 B of source (69,846 -> 70,709 B; 289 B without comment lines).

### boink: animation directives from the core schema (docs/BOINK_SCHEMA.md D3, ANIMATION_DESIGN A6)

- New directive form `static` in `zig/boink/src/schema.zig`: an entry names a Roc function that gives a `Static` attribute (`call`), the Roc expression of its argument with `{arg}` (`arg`), the module to import (`module`), the modifiers and their methods (`mods`), a placement rule (`place`, `any` for now) and a set of known args for the language server (`arg_set`, `arg_sets`). gen has no animation name: every name comes from the `.zon`.
- `packages/core/boink.zon`: the entries `transition:`, `in:` and `out:`, with `|local` (no method) and `|global` (`.global()`), and the known kind `css`. `<p in:css|global>` lowers to `Anim.intro(Anim.css({}).global())`; a value `in:css={{...}}` takes the place of `{}`. In the op list the call is wrapped in the generated `boink_static_spec(...)`, so the host gets the same op 10 as from the L3 form. `animate:` is step D5 and stays an unknown directive.
- New errors: a directive value that reads a name of the template (a model field, an item, an index, a constant, `model`) is `DIRECTIVE` at the name (O4); an unknown modifier is `MODIFIER` and lists the entry's modifiers; `in:` without a kind and a text value are `DIRECTIVE`. A wrong kind (`in:fdae`) or a wrong value type is reported by `roc check` at the kind or the value in the `.boink` file (one extra line-map entry per directive).
- `packages/core/Anim.roc`: `Anim.transition`, `Anim.intro`, `Anim.outro : Anim -> Attr(s)` and `Anim.global : Anim -> Anim` (core, the engine contract). `Anim.css` is a function of an options record: `Anim.css({})` (O2). `Html.transition`, `Html.intro` and `Html.outro` stay as aliases.
- `boink explain` gives a `static` row for each directive: its call, reads nothing.
- Language server: completion of `transition:`, `in:`, `out:`, of the kinds after `in:` and of the modifiers after `in:css|`; hover of a directive name with its doc, the Roc code boink writes, and the docs of the kind and the modifiers. All from the schema.
- The core directives come after the frontend's own in messages and completion (`bind:`, `class:`, `style:`, `transition:`, `in:`, `out:`). The message of `err_directive_unknown` lists the new directives.
- `zig/boink/build.zig` gives boink the two schema modules, so `cd zig/boink && zig build` works again (broken since D2).
- Goldens: `tests/boink/anim_directives` (the three directives, `|global`, `|local`, a script name as value, an explain file, and `roc test` against the L3 twin), `check_map_anim`, `err_directive_reads_model`, `err_directive_mod`, `err_directive_component`.
- No change for templates without these directives: their emit, explain, gen `.roc` and `.roc.map` are byte-identical.
- Fix: `state=x` (no braces) on a component is a `COMPONENT` error, not a panic (in boink since before D1; found by the language server's cut-out sweep of the new golden).
- To do outside D3: the five callers of `Anim.css` in `tests/desktop/queue/` and `tests/parity/dialog/` need `Anim.css({})`; `tests/lsp/client.py` needs the new completion list.

### boink: the frontend schema (docs/BOINK_SCHEMA.md D2, TEMPLATE_TARGETS T5)

- The vocabulary of a frontend is data now, not code in the parser or the generator. `packages/html/boink.zon` holds the HTML tables: void elements, raw-text elements, the hole kinds of attributes, the flag attributes, the live `value` attributes, the `on<event>` names, the `bind:` table, the directives (`bind:`, `class:` with its `class` attribute, `style:` as a hole), the pass prefixes (`xlink`, `xml`, `xmlns`) and the subscriptions `window`, `url`, `media` (with the media features). `packages/core/boink.zon` holds `port`, `every` and `task`; every frontend schema includes it.
- `zig/boink/src/schema.zig`: the `Schema` type, the `include` merge (at comptime) and the lookups. build.zig gives each `.zon` to boink as a module, so boink embeds the schemas at build time.
- The parser (void elements), gen (directives, holes, `bind:`, `class:`, subscriptions) and the language server (element, attribute, directive and event completion, media features, void elements) read the schema.
- New error: a `prefix:name` attribute with a prefix that the schema does not know is `UNKNOWN DIRECTIVE` at the attribute (`fade:in`, `on:click`, `:odd`). `xlink:`, `xml:` and `xmlns:` stay plain attributes. No template in the tree uses another prefix. Golden: `tests/boink/err_directive_unknown`.
- No other change: the output of every template in `tests/` and `examples/` (emit, explain, explain --json, gen `.roc` and `.roc.map`) and the 78 release wasm files are byte-identical; the language server answers 13,625 of 13,628 completion and hover requests the same (the 3 others are in the new error golden).
- `scripts/dev-desktop.sh --mutant` builds boink with the two schema modules.

### A general attribute grammar in the boink parser (docs/BOINK_SCHEMA.md D1)

- `zig/boink/src/parse.zig`: the parser knows no directive name. An attribute name is `prefix:arg|mod|mod`, the built-in `on<ev>|mod` form, or a plain `name`. `parse.Attr` has `form`, `prefix`, `arg` and `mods` in place of `kind`, `base` and `mode`.
- `zig/boink/src/gen.zig`: gen gives each prefix its meaning (`bind`, `class`, `style`; any other prefix stays a plain attribute, as before) and does the modifier checks (`|quiet`, an unknown modifier, a modifier on a non-handler) with the same titles, texts and places. The checks run first, before the checks of the model.
- No change in output: the generated Roc, line maps, `boink explain` and every message of the `.boink` files in `tests/` and `examples/` are byte-identical. One edge: a file with a modifier error and a later syntax error now reports the syntax error (the parser reads to the end before the modifier check).
- Tests: a parser unit test of `prefix`, `arg` and `mods`; a gen unit test of the moved checks (titles, texts, places, the first in source order).
- Docs: docs/BOINK_SCHEMA.md (directives from the frontend schema; decisions O1 to O7; steps D1 to D5). TEMPLATE_TARGETS 5.2: T5 before A6, T3's format question closed, the HTML part of T9 in D2 and D3. ANIMATION_DESIGN: A6 is D3 and D5, A7 is D4.

### Revival of leaving blocks on the desktop (docs/ANIMATION_DESIGN.md A5, desktop half)

- Desktop engine adapter: the hook `revive`, op `REVIVE(14) a=first b=last c=base` (the base handle of the block's clone). Revival is now on for the desktop. A late `boink_engine_left` for a revived block gives 0.
- Desktop host: at REVIVE the Blitz applier finds the block's leave by its clone's base handle and drops it (no `left`), takes `inert` and the router's leaving mark off its own nodes (a leaving block under it keeps its own), and moves its playing elements to the enter phase (`data-enter data-transition`, no `data-leave`; `data-closed` goes after a style pass), so the Stylo transitions reverse from their current value.
- Tests: `tests/parity/dialog/dialog_revive.txt` runs on the desktop with the web's values (0.5, 0.75, 1; its attribute steps are now shared); `tests/desktop/queue/revive.txt` (the tasks of a block stop when it starts to leave and do not start again at its revival; its task node does); the window check `guard_window_check` (`scripts/desktop.sh window`: the loop wakes at the 10 s guard of a leave with no other input).

### Revival of leaving blocks (docs/ANIMATION_DESIGN.md A5, shared part)

- Engine (`hostlib/engine`): when a refresh mounts a block while the same block is still leaving (the same `show` part, the same `switch` branch and key, the same keyed `each` key), the leaving block comes back instead of a new clone. It goes back to the live tree, its subscriptions start again, every hole and slot under it is called (so it shows the current model), an item moves to its new place, and the host gets the optional hook `revive(i)`. A later `left(handle)` for it is a no-op that returns false. A host without `revive` mounts a new block as before; DVUI is unchanged.
- Web: op `REVIVE(14) first last`. `runtime.js` cancels the range's pending leave wait (no `boink_left`), makes its nodes take events again, and moves its elements to the enter phase (`data-enter data-transition`, no `data-leave data-closed`), so the CSS transitions reverse from their current value.
- Tests: 9 new tests in `hostlib/engine/engine_anim_test.zig` (show, show with sets, switch, switch with one template, keyed each with a reorder, `left` after a revival, nested, `devSwap`, a quiet write; no leak); the dialog parity script `tests/parity/dialog/dialog_revive.txt` (a toggle at 50 %: one element, opacity 0.5, 0.75, 1).
- The web release host grows by 850 B per app (+943 B of code).

### Leaving blocks and the `css` transition on the desktop (docs/ANIMATION_DESIGN.md A4, desktop half)

- Desktop engine adapter: the hooks `intro`, `leave` and `onLeave` (the tasks of a frozen block are canceled as it leaves), ops `INTRO(12)` and `LEAVE(13)` with the base handle of the block's clone, the export `boink_engine_left`.
- Desktop host: the Blitz applier runs Headless UI v2's phase attributes on the marked elements of the block's own clone and the global ones, makes a leaving range inert (no hit, no focus, its events reach no handler), and calls the engine's `left` when no animation that is not finished runs under the range (infinite ones aside) or after the 10 s guard (the animation clock). The render law skips leaving nodes and the phase attributes; the harness's `expect animating` is true while a leave waits. The window loop wakes at the guard; with no Blitz document every leave ends at once.
- Blitz patch 0052: `get_animations` gives the end time of each entry (Web Animations 1 "end time", `getComputedTiming().endTime`).
- Tests: the dialog parity scripts run on the desktop with the same values (their attribute steps are now shared), `tests/desktop/queue/leave.txt` and `tests/desktop/m0/leave.txt`.

### Leaving blocks and the `css` transition (docs/ANIMATION_DESIGN.md A4, shared part)

- `Html.transition`, `Html.intro`, `Html.outro : Anim -> Attr(s)` and the new core module `Anim` with `Anim.css`. They are static attributes (`data-boink-t`, `data-boink-in`, `data-boink-out` with the spec `"css"`), so the static render and the render law see them. An app that does not use them gets no extra bytes.
- Engine (`hostlib/engine`): `compile.zig` sets the animation bits of a template from the marked elements of its own (`ANIM_IN`, `ANIM_OUT`, the global bits when the last token of a spec is `global`, `ANIM_FLIP` for A8); a marked element gets a ref. A block that a refresh removes and that has an outro (its own, or a global one under it) leaves: the host gets `LEAVE`, the block and its children are frozen (not live: no refresh, no handler, no reply, their subscriptions stop) and move to the slot's `gone` list, and the nodes stay until the host calls `left(handle)`. A block that a refresh mounts plays its intro (`INTRO`); the first mount and a mount in a new parent play none (a global one plays with its outer block). A block removed while blocks under it are leaving removes their nodes first. A host without the `leave` hook (DVUI) is as before.
- Web: ops `INTRO(12) first last` and `LEAVE(13) block first last`, the export `boink_left(block) -> u32`. `runtime.js` runs Headless UI v2's phase attributes (`data-closed`, `data-enter`, `data-leave`, `data-transition`) on the marked elements of the block's own template and the global ones, makes a leaving range inert (its events reach no handler), waits for `getAnimations({ subtree: true })` (infinite ones aside; a 10 s guard), then calls `boink_left`. The render law skips leaving nodes and the four phase attributes. Reduced motion follows the app's CSS.
- Tests: `hostlib/engine/engine_anim_test.zig` (leaving blocks, nested leaves, a parent removed, global, the debug check, `devSwap`/`devDeinit`, no leak); the dialog parity scripts `dialog_open.txt` and `dialog_motion.txt` (values mid-way, nodes present at 100 ms and gone after 250 ms, reduced motion); `tests/e2e/parity.mjs` gets `expect count`, `expect attr`, `expect noattr`.
- The web release host grows by about 1.9 KB of code (measured in docs/ANIMATION_DESIGN.md 8.3).

### DVUI labels: read and write sets on the DVUI host (docs/BOINK_CONSOLIDATE.md C4b)

- The DVUI host reads the read and write sets (`sets` in `platforms/dvui/host/engine/engine.zig`): a write skips the holes whose labels it misses, as on the web and desktop hosts. An unlabelled hole or handler is all, so an app without labels calls the same holes as before; the quiet bit stays only on `on_select` (`.quiet()` now changes nothing; C4c removes it).
- `Dvui.scope(labels, child)` and the prop method `.writes(labels)` (`Prop.writes`), as `Html.scope` and `Attr.writes`. A task keeps the write set of the handler or task node that started it (its label scope), and its writes refresh only the holes that read it (`tasks.zig`). No `=` labels: the DVUI host has no edit reports.
- Labels in `examples/dvui/todos.roc`, `tailwind/todos.roc`, `search.roc`, `signup.roc`, `tests/dvui/apps/todos_css.roc`, `lists.roc`: todos 102 -> 76 hole calls over 19 steps (typing 4 -> 1), signup 90 -> 22, lists 207 -> 89; no script calls more holes. The check host reports no broken read set in any DVUI script.
- `tests/dvui/real/run.sh` exits on TERM and INT after the clean-up.

### The colour scheme and reduced motion in Roc (docs/COLOR_SCHEME_DESIGN.md, Q6b)

- `Html.on_scheme : ([Light, Dark], s -> s) -> View(s)` and `Html.on_reduced_motion : (Bool, s -> s) -> View(s)`: the handler runs once when the node mounts, then on each change of `prefers-color-scheme` or `prefers-reduced-motion`. The wire is the subscription kind `"media"`. An app that does not use them gets no extra bytes.
- Web: `runtime.js` follows `matchMedia`. Desktop: the host takes the value from the window document (the XDG portal, `ThemeChanged`), and the mount values come before the first frame. The desktop harness steps `scheme` and `motion` go through the same path.
- `examples/desktop/todos.roc`: the Theme button shows the system's scheme from `Html.on_scheme` ("Theme: system (light)" or "Theme: system (dark)"), or "Theme: dark" when the button forces dark. `tests/desktop/queue/scheme.txt` checks the label after each `scheme` step.
- `boink lsp`: `tests/lsp/client.py` checks the completion of the `feature` values and the attributes of `<boink:media>` through the server.

### The `each_with` fingerprint is gone (docs/BOINK_CONSOLIDATE.md C2)

- `Lift.each_with` and boink's outer-field `{#each}` give no `Str.inspect` fingerprint of the shared state, and the engine and `TestHost` call no watched hole for them. A write that reaches the list refreshes all its items, an item write too: with a pair scope (`scope("rows|shared", ...)`) or boink's set, a write of the shared side; unlabelled (all), or on a host without sets, every write. Wider for an unlabelled list, never wrong. Apps with an `each_with` are smaller.

### `<boink:media>` in templates (docs/COLOR_SCHEME_DESIGN.md M3)

- `<boink:media feature="prefers-color-scheme" on={...} />` and `<boink:media feature="prefers-reduced-motion" on={...} />` lower to the subscription of `Html.on_scheme` and `Html.on_reduced_motion`: `Sub("media", "<feature>\n<keyword>\n<keyword>", On("media", ...))`. `event` is the keyword (`"dark"` or `"light"`, `"reduce"` or `"no-preference"`). The handler runs once when the node mounts, then on each change (docs/TEMPLATES_DESIGN.md 4.7).
- boink keeps the feature table (`media_features`, `zig/boink/src/gen.zig`). An unknown feature, a missing `on` and children are the error `SUBSCRIPTION`.
- `boink lsp` completes `boink:media`, its attributes `feature` and `on`, and the values of `feature` from the same table.

### The `focus_keyed` engine path is gone (docs/BOINK_CONSOLIDATE.md C1)

- Op 7 with `n` 0 and no label mark is a plain scope: its child, with the sets of the scope around it. It makes no slot and no block, so a write in one such scope refreshes its siblings. No form of `Html` or `Lift` made the old keyed scope since W6. The engine loses `SLOT_KEYED`, the block kind `keyed`, the sibling skip and its debug check line; `TestHost` treats every `View.Keyed` as a plain scope.

### Plain builds do not choose keep (docs/BUILD_FLAVORS.md S7)

- An app that exposes `keep` builds on the plain platform with `scripts/roc-build-app.sh` and `scripts/desktop.sh build`. Only `boink dev` (`boink build --dev-keep`) chooses the keep flavors. For tests: the `keep` word of `roc-build-app.sh`, and `BOINK_DEV_KEEP=1` for `scripts/desktop.sh` and the SDK's `bin/boink-build`.
- The desktop D4e test (`tests/desktop/dev/run.sh --selftest-keep-tpl`) runs `boink dev --host=desktop`; `--keep-stage` and `tests/desktop/dev/keep_stage.zig` are gone.

### `boink dev --host=desktop` (docs/TEMPLATES_DESIGN.md 12.1, D3)

- `boink dev app.roc` runs an app of `platforms/desktop/` on the desktop host (`--host=desktop`; words after `--` go to the app). Level 1: a good build restarts the app (SIGTERM, Windows: the quit file) with `BOINK_DEV_STATE` and `BOINK_DEV_BUILD`; a failed build goes to `dev-error`, over the windows. Level 2: a markup edit of a template writes `dev-specs` and runs no build. Level 3: the model is kept over a build (`ops_keep_dev`). boink writes the desktop flavors and runs `scripts/desktop.sh dev-host` first (`--no-host-build` skips it).
- `boink build --dev-keep` picks every flavor from the one table of `zig/boink/src/flavor.zig` (`docs/BUILD_FLAVORS.md` S5): desktop apps get `keep.roc`, `ops_keep.roc` or `ops_keep_dev.roc`.
- `zig build` writes the web flavor files only when they change, so their mtimes stay.

### Gates leave `Html` (docs/BOINK_CONSOLIDATE.md C3)

- `Html.each_eq`, `focus_eq`, `memo` and `each_policy` are gone, with the web gates flavors (`gates.roc`, `gates-release.roc`, `gates-keep.roc`), their hosts and the release bundles `boink-signals-gates` and `boink-signals-gates-check`. Use labels (`Html.scope`, `.writes`); the `Html.scope` docs say how to narrow a reply or task write that writes all. The desktop host builds the engine without gates by default (`BOINK_ENGINE_GATES=1` puts them back). DVUI keeps its gates.

### The project is Boink (docs/BOINK_RENAME.md)

Boink is the Shpadoinkle architecture in Roc. The old names below are not kept: there
are no aliases and no `shpc` shim. The entries below this one use the old names.

| Old | New |
|---|---|
| `shpc` (CLI, `zig/shpc/`, build step `shpc`) | `boink` (`zig/boink/`, build step `boink`) |
| `.shp` templates | `.boink` templates |
| `platforms/shpadoinkle/` | `platforms/web/` |
| Release bundles `shpadoinkle`, `shpadoinkle-html`, `shpadoinkle-signals` | `boink`, `boink-html`, `boink-signals` |
| Template examples `*_shp` (`examples/todomvc_shp`) | `*_tpl` (`examples/todomvc_tpl`) |
| `tests/shpc/` | `tests/boink/` |
| Build steps `e2e-shp`, `e2e-shp-port`, `e2e-shpc`, `shpc-test`, `shpc-lsp-test`, option `-Dshp-release` | `e2e-web`, `e2e-web-port`, `e2e-templates`, `boink-test`, `boink-lsp-test`, `-Dboink-release` |
| CI steps `shpc-lsp`, `e2e-shp` (`scripts/ci.sh`) | `boink-lsp`, `e2e-web` |
| Prefixes `shp_`, `SHP_`, `shp-`, `--shp-` (generated Roc names, C ABI `shp_engine_*`, environment variables, CLI flags, CSS names) | `boink_`, `BOINK_`, `boink-`, `--boink-` |
| Template tags `<shp:port>` and the other subscriptions | `<boink:port>` |
| Staged copy `<app dir>/.shpc/` | `<app dir>/.boink/` |
| Docs `SHPADOINKLE_*.md`, `ROC_SHPADOINKLE_WITH_SIGNALS.md`, `SHPC_DESIGN.md`, `SHPC_TARGETS.md` | `BOINK_*.md`, `BOINK_SIGNALS.md`, `TEMPLATES_DESIGN.md`, `TEMPLATE_TARGETS.md` |
| Editors: `editors/tree-sitter-shp`, Zed language `Shp` | `editors/tree-sitter-boink`, Zed language `Boink` (extension id `boink`) |

`dist/0.0.1/` keeps the old names. The next release, 0.1.0, is the first Boink release.
The generated Roc and the release wasm change only in their strings: a renamed name is a
longer or shorter string.

### Build: every web flavor from `boink flavor` (S2 to S4)

- build.zig makes every web flavor file (11) with `zig/boink/src/flavor.zig`. Its old
  generators `platformFlavor`, `platformFlavorDir`, `devPlatform` and `keepFlavor` are gone.
  Each file has a new one-line header; the code is the same, and every app wasm is
  byte-identical (`docs/BUILD_FLAVORS.md` 6.2, 6.3).
- `scripts/roc-build-app.sh` writes no flavor file: it picks the file with
  `boink flavor --pick`. So two parallel template app builds no longer write the same
  `ops.roc.tmp`. A flavor word (`ops`, `release`, `release-ops`, `release-nosets`) or an
  app that exposes `keep` now needs boink (`BOINK` or `zig-out/bin/boink`).
- `scripts/release.sh` makes the main.roc of its four platform bundles with `boink flavor`
  and keeps only its bundle edits. The bundles and their names do not change.
  `zig build release` builds boink first.

### Tooling: `boink flavor`, one generator of the platform flavors (S1)

- New `zig/boink/src/flavor.zig` and the command `boink flavor` (`docs/BUILD_FLAVORS.md`).
  `boink flavor --platform=web|desktop --axes=ops,keep [-o out.roc] main.roc` writes a flavor
  of a platform's main.roc. Each axis edit (ops, gates, keep, dev, release, nosets) is
  written once, with a row of texts per platform.
- `--pick` gives the flavor file name of (platform, axes) from one table with the web and
  desktop rows and today's names; `--list` prints the table.
- Test: `tests/boink/flavor/run.sh` (in `zig build boink-test`): the 11 web and 5 desktop
  files of the old generators equal the output, except the header line.
- No caller uses it yet: build.zig, the scripts and `boink dev` do not change (S2 to S6).

### CI: the Boink browser suite in two steps

- The CI step `e2e-web` took 562 s of the 600 s cap of a job. It is now two steps,
  `e2e-web-1` and `e2e-web-2` (`zig build e2e-web-1`, `e2e-web-2`), of about equal time.
  `zig build e2e-web` still runs all the tests in one step.
- `tests/e2e/parts.txt` gives the part of each test. `scripts/e2e-web-parts.sh check` (run
  by every `e2e-web` step) fails when a test is in no part or in two parts.
- The `e2e-web` steps build only the Boink examples (new step `web-apps`), not the Joy and
  calculator apps.

### Tooling: `boink dev` keeps the model over a build on the web (D4d)

- The dev page saves the model (`keep_save`) when it goes, in `sessionStorage`. The next
  page gives it to the host before `start` (`keep_put`), and `start` runs `init!`, then
  `keep.load`. So an edit and a build, or a browser refresh, keep the model. This is dev
  mode only: `dev.mjs` serves `runtime.js` with the one line that puts the text, and the
  file `runtime.js` does not change.
- One terminal line per reload: `boink dev: kept (N bytes)` or
  `boink dev: not kept: <reason>; fresh start`. The reason is the one `keep.load` gives, or why
  the build has no `keep` (`.boink/<app>.keep`). A "not kept" also shows a notice at the top
  of the page that takes no clicks.
- The `reload` message of `boink dev` has a new field, `nokeep`. `dev.mjs` has a new route,
  `POST /__boink/keep`.
- Fix: `dev-client.js` took the root element (`id="app"`) for `window.app` before the mount.

### Engine: a dev swap frees its memory, the engine gives the root (D3a)

- `hostlib/engine/engine.zig` has `rootBlock()` (the live root block), `removeRoot()` (a
  host's unmount) and, with `H.dev` only, `devDeinit()`: it frees the templates, the op list
  of the last `devSwap` with its strings, and the view it borrows from. A host no longer
  tracks the allocations of a swap or assumes that block 0 is the root
  (docs/TEMPLATES_DESIGN.md 12.1, D3a result).
- `devSwap` mounts its new root in block 0 also when the generation of block 0 wraps
  (after 4096 swaps). Before, the root was then another block, and the refresh, which
  starts at block 0, read a freed block.
- New test `hostlib/engine/engine_dev_test.zig` (in `zig build test`).
- The release wasm does not change (byte-identical).

### Tooling: `boink dev` keeps the model in its copy of the app (D4b)

- `boink dev` stages every app in `<app dir>/.boink/<app>/`, L3 apps too (docs/DEV-MODEL-KEEP.md
  7.1). When the app has no `keep`, the copy gets `keep` in its header and two lines at its
  end: `keep : Ctx.Keep(Model)` and a `keep` that uses the derived JSON codec. The app's
  source does not change. An app that exposes its own `keep` is left as it is.
- The build uses the platform's keep flavor when `keep` is exposed: `keep.roc`,
  `gates-keep.roc`, or `dev-keep.roc` for a template app. `zig build` now makes these three
  (`build.zig` `keepFlavor`); `scripts/roc-build-app.sh` uses the first two and still makes
  `ops-keep.roc`.
- A model with no codec: when roc's errors are only in the added lines, boink builds without
  them and prints one line that names the type, for example
  ``boink dev: the model is not kept over a build: no JSON codec for `Random.Seed`. Fix: ...``.
  It prints the line once for each type text; `.boink/<app>.keep` holds the state.
- `boink build --dev-keep` does this; `boink dev` passes it. Other commands do not change, and
  the release wasm is byte-identical.
- New test `tests/boink/dev_keep/run.sh` (part of `zig build boink-test`, which now also
  builds the hosts).

### Core and web: `Ctx.Keep`, the platform side of dev mode level 3 (D4a)

- core: new alias `Ctx.Keep(s) : { save : s -> Try(Str, Str), load : Str, s -> Try(s, Str) }`
  (docs/DEV-MODEL-KEEP.md 7.1). An app exposes `keep : Ctx.Keep(Model)` to keep its model
  over a rebuild. It is an alias, so a record of that type is a `Keep` (a type module
  cannot export an alias, so it is in `Ctx`, which apps import already).
- Web platform: every check flavor provides `roc_keep_save : Box(Model) -> Try(Str, Str)`
  and `roc_keep_load : Str, Box(Model) -> Try(Box(Model), Str)`, as the desktop does. The
  plain flavors give `Err("no keep")`. An app that exposes `keep` gets the `keep` flavor
  from `scripts/roc-build-app.sh` (`keep.roc`, `ops-keep.roc` for a template app,
  `gates-keep.roc`), which calls the app's `keep`.
- The check host exports, for the dev server of D4d:

  | Export | Does |
  |---|---|
  | `keep_save()` | the model through `keep.save`: a pointer to `[1, len, text]`, or `[0, len, reason]` |
  | `keep_put(ptr, len)` | the saved text (from `js_alloc`) for the next `start` |
  | `keep_status()` | the load in the last `start`: `[0, 0]` no text, `[1, 0]` kept, `[2, len, reason]` |

  `start` runs `init!`, then `keep.load(text, fresh)` when a text was put. If the load
  fails, the model of `init!` stays.
- A release flavor (`release`, `release-ops`, `release-nosets`, `gates-release`) has no
  keep and ignores an app's `keep`: the release wasm of counter, todomvc, jsbench,
  todomvc_shp and gates is byte-identical to the one before this change.
- New test `tests/keep/run.sh` (`zig build keep-test`, part of `zig build test`): the
  TodoMVC model (from `examples/todomvc` and from its template) through both functions in
  node, a refused load, "no keep" on the plain flavor, and a release build with `keep`
  that is byte-identical to one without.

### Tooling: `shpc dev` level 2, markup with no build (D2)

- An edit of a `.shp` file that changes only markup (static text, static attributes and
  classes, elements, a moved hole) reaches the page with no build in about 50 ms, and the
  app keeps its model: the todos typed before stay (docs/SHPC_DESIGN.md 12.1, D2 result).
  Any other edit builds as before (level 1); the terminal says why.
- A template app on the web platform now builds in `shpc dev` on the dev platform
  `platforms/shpadoinkle/dev.roc` (made by `zig build`, with the dev host
  `targets/dev/`): the check host with the app's op list and the dev-only export
  `dev_specs`. `zig build host` makes it; the release hosts do not change.
- The default `--poll-ms` of `shpc dev` is 25 (it was 100).
- `runtime.js`: the app object has `devApply`, for the dev page.

### Tooling: `shpc dev` on the web host, level 1 (D1)

- New command `shpc dev [--port=N] [--poll-ms=N] [--max-seconds=N] [shpc build options] app.roc`
  (docs/SHPC_DESIGN.md 12.1). It serves the app at `http://127.0.0.1:<port>/` (default 8788),
  builds it (`--opt=dev` by default: about 0.6 s for the L3 TodoMVC, 0.2 s for the template
  TodoMVC), polls the stamps of the app directory's files (no inotify) and builds again after
  a change. A good build loads the page again. A failed build prints its report in the
  terminal and shows it over the page; the page keeps running the last good build. It works
  for an L3 app and for a template app.
- The dev server is `platforms/shpadoinkle/www/dev.mjs` (Node), with the page side
  `dev-client.js`; shpc starts it and sends it its messages on stdin, and the server sends
  them to the page over an event stream (SSE). `runtime.js` and the hosts do not change, and
  the release copies only `runtime.js`, so a release build is the same as before.
- New test `scripts/dev-web.sh` (`tests/e2e/dev_web.mjs`, CI step `dev-web`): it edits copies
  of `examples/todomvc` and `examples/todomvc_shp` while `shpc dev` serves them.

### Web: event data of transition and animation events, the parity test (A3w)

- `runtime.js` gives a transition or animation event (`transitionrun`, `transitionend`,
  `animationstart`, ...) its property or animation name as event data, then " ::before" or
  " ::after" when a pseudo-element runs it: `Html.on("transitionend", ...)` gets "opacity",
  an animation of a `::before` gives "fadein ::before". It was "" for a `div`, so a handler
  could not tell apart the events of a Tailwind `transition`, which animates many
  properties. The desktop host gets the same format with its queue item Q8g.
- New test `tests/e2e/parity.mjs` (`scripts/parity-web.sh`, CI step `parity-web`): the web
  half of the animation parity check (docs/ANIMATION_DESIGN.md 8.2). It steps the desktop
  harness scripts of `tests/parity/anim/` (CSS and Tailwind transitions, `@keyframes`,
  reduced motion, `@starting-style`, `::before`, the eight event kinds with their data)
  against `tests/parity/anim/anim_web.roc` in headless Chromium, on a virtual animation
  clock. The desktop host runs the same scripts; a line `web: <step>` is for the web only.

### Web: templates build on their op list, quiet is gone (W7, breaking)

- A template app (an app directory with `.shp` files) is built the ops way by default:
  `scripts/roc-build-app.sh` with no flavor gives `ops` (the check host), `release` gives
  `release-ops`. So `zig build apps`, `e2e-shp` and `scripts/shpc-e2e.sh` run the op list
  with its read and write sets. The view flavor (`Template.lower(view)` of a template) is
  gone; the template's `View` stays for the render law and for the test-only
  `release-nosets` baseline of `scripts/shpc-ops-diff.sh`. `shpc-e2e.sh` takes no flavor
  (`ops` is accepted and changes nothing) and builds into `build/shpc-<opt>/`.
- **Breaking**: shpc 0.14.0 rejects `|quiet` ("QUIET IS GONE"; it warned in 0.13.0). The
  inferred mode 2 is gone too: a root handler that writes no list gets mode 0, and
  `shpc explain` calls it `no list`. Its sets miss the keys of every list, so on a host
  with sets it wakes what quiet woke.
- On a host with sets the engine clears every quiet bit but `on_select`'s (code 23), also
  of a handler with no stated set. The check host's line for a broken select is
  `select handler: ...` there (`quiet handler: ...` on the DVUI host, which has no sets
  and keeps `Prop.quiet`).
- A task or reply started by a subscription (a task node) writes the subscription's set,
  not all: in `scope("@local", ...)` it refreshes only its item (`examples/shared` "auto").
- Not done: the release bundles have no `ops` flavor, so a template app built against a
  bundle URL still lowers its view, now without the quiet hint.
- An item label (`rows[].n`) keeps its lists for an each at any item depth (it was depth by
  depth, and past depth 3 not at all): narrower, never wider.
- Smaller hosts: the L3 apps are 747 to 909 bytes smaller than at W6 (counter 65,452,
  jsbench 89,358, TodoMVC 110,648, stress 138,653 at `--opt=size`).

### Web: read sets on every host, item labels, old write forms removed (W6, breaking)

- Every web host reads the read and write sets of a template and the labels of L3
  (`Html.scope`, `.writes(...)`): the check and release hosts, with and without gates.
  `scripts/roc-build-app.sh`'s `ops` and `release-ops` flavors now only swap the view for
  a template's op list; an L3 app needs no `ops` export. A test-only release host without
  sets (`release-nosets`) is the baseline of `scripts/shpc-ops-diff.sh` and `l3-sets.sh`.
- New: an item segment `[]` in a write label names items of a list and promises the list
  stays (length, order, keys): `.writes("rows[].n")` from the root, `.writes("[].n")` in the
  item view under `scope("rows", ...)`. The host then calls no keys hole for that list; the
  check host reports a broken promise as `item label: ...` (docs/SHPADOINKLE_WRITES.md 3.7).
- **Breaking**: removed from `Html`, with no alias:

  | Removed | Use |
  |---|---|
  | `on_at(lens, event, f)`, `on_input_at(lens, f)`, `on_click_at(lens, f)` | `on(event, \|v, m\| lens.modify(m, \|a\| f(v, a)))`, `on_input(...)`, `on_click(...)` with `.writes("path")`, or inside a `scope("path", ...)` |
  | `.quiet()` (`Attr.quiet`) | `.writes(labels)`; `rows[].f` for a write of items that keeps the list. `Attr.quiet` stays only for DVUI's `Prop.quiet`; a host with sets ignores it |
  | `focus_keyed(key, lens, view)` | `scope("path", focus(lens, view))` |
  | `focus_shared(local, view)`, `focus_with(local, sh, view)` | `scope("local\|shared", focus(local.with_shared(sh), view))` (`Lens.shared({})` for the `shared` field) |
  | `each_shared(lens, key, item)` | `scope("rows\|shared", each_with(lens, key, Lens.shared({}), item))` |
  | `each_shared_eq`, `each_with_eq` | `each_with` under a pair scope (`Lift.each_with_eq` stays for `Dvui`) |

- An `each_with` belongs right under a pair scope (`scope("rows|shared", ...)`): then the
  host calls no `Str.inspect` fingerprint. One that is not labelled watches every write
  (under a plain label scope it used to miss writes of the shared part) and keeps the
  fingerprint.
- New: in an item of an `each_with` under a pair, `scope("@local", ...)` makes the
  handlers, their replies and their task writes in it write only the item's side, so a
  reply or task that updates its own row refreshes only that row (`@shared`: the shared
  side).
- `Lift.each_eq` / `Html.each_eq` emit gate, stored mark, each: on a host without the gate
  engine the edit reports of an `on_edit` apply to it.
- With sets the quiet bit of a handler or task that states its set is ignored (except
  `on_select`).
- shpc 0.13.0: `|quiet` warns ("QUIET IS GONE"; an error in the next release) and the mode
  is inferred as without it; a write through an item binding `t.f = e` gets the label
  `xs[].f` when `f` is not a field the key reads and the list is not derived. The inferred
  mode 2 stays: the view flavor (no sets in its ops) has no other hint.

### DVUI platform: renamed and frozen (breaking paths)

- The DVUI desktop platform is frozen as of 2026-11-21: bug fixes only, no new features.
  It is superseded by the Blitz-based `desktop` platform (in development) and kept as a
  working reference and fallback until that reaches parity. What was left to do:
  docs/gpu/DVUI-FROZEN.md.
- **Breaking (paths)**: `platforms/desktop` is now `platforms/dvui`, and likewise
  `examples/dvui`, `tests/dvui`, `tests/unit/dvui` and `docs/dvui` (`packages/dvui` is
  unchanged). An app header changes `platforms/desktop/main.roc` to `platforms/dvui/main.roc`.
  Entries below this one keep the old paths.
- **Breaking (build)**: the `desktop-*` build steps are `dvui-*` (`desktop-test-dvui` is
  `dvui-test-walk`), `-Ddesktop` is `-Ddvui` (also `-Ddvui-optimize`, `-Ddvui-tsan`), apps
  install to `zig-out/dvui/`, the prebuilt hosts to `zig-out/dvui-release/`.
  `scripts/package-desktop.sh` is `scripts/package-dvui.sh`; the SDK archive is
  `shpadoinkle-dvui-sdk-<version>.tar.gz` with the platform in `shpadoinkle-dvui-platform/`
  (and `shpadoinkle-dvui-platform-headless/`). The CI steps in `scripts/ci.sh` are renamed
  the same way. `scripts/api-check.sh` still reads older refs' `examples/desktop`.

### Desktop: the CSS layout is the default (breaking)

- **Breaking**: every window is laid out by the Taffy port (CSS flexbox, grid, block,
  absolute positioning; docs/desktop/CONCEPTS.md, "Layout"). The typed props keep their
  meaning as CSS with fixed defaults (items at the start of the cross axis, `Fill` is
  `flex: 1 1 auto` plus `align-self: stretch` on the cross axis, `equal` is `flex: 1 1 0`);
  a box whose `display` comes from the author's CSS uses CSS's initial values (its items
  stretch, as in a browser). What can change in a typed view: an `equal` row's children
  fill their slots, a grid's cells fill their column, an explicit height beats
  `align(Stretch)`, a `range_slider` is as tall as a slider (24 px, was 4), a widget's box
  no longer includes the gap before it (test coordinates near a widget's start edge move
  by the gap), and measured heights are whole pixels (DVUI's 15.97 px text line is 16).
  docs/desktop/TROUBLESHOOTING.md, "The layout changed", has the fixes.
- **Deprecated**: `Dvui.layout(Dvui)` and `SHP_LAYOUT=dvui` (DVUI's own layout, for one
  window or all) are kept for one release as an opt-out. **Planned removal** in the next
  release: the DVUI layout path and the host's emulations it needs (the `gap` margins, the
  `justify` spacers, `grid_cols` column sizing and the flow `justify` lines,
  `widgets3.flowJustify`). `SHP_LAYOUT=css` and `Dvui.layout(Css)` stay valid (the default).
- A composite widget's content (tabs, expander, popover, a button's content) is measured
  again after its first walk when a widget inside it was measured for the first time, so a
  new tab or window settles one frame sooner (the widgets example: 2 frames, was 3).
- Tests: the default `.rects` goldens are the CSS layout's (the former
  `tests/desktop/goldens/css/`); the DVUI layout's moved to `tests/desktop/goldens/dvui/`
  and run under `SHP_LAYOUT=dvui` until the removal (`desktop-test-dvui`, and the window
  suite's second pass with `widgets-dvui.txt`).

### Desktop: Taffy layout (styling M3)

- A window can be laid out by the Zig port of Taffy (`zig/taffy`): flexbox, grid, block and
  absolute positioning with CSS's semantics, the typed props keeping their meaning
  (docs/gpu/DESIGN.md "CSS M3: Taffy layout"). Opt-in: `Dvui.layout(Css)` on a window, or
  `SHP_LAYOUT=css` for every window; DVUI's own layout stays the default.
- Layout runs only when something layout-related changed (mount, unmount, a layout prop or
  CSS winner, a resize, a measured widget's size); idle frames do no layout work. Text is
  measured with DVUI's fonts; DVUI composite widgets by their recorded min size.
- CSS margins, insets, `position: absolute`, `flex-basis`, grid templates, areas and
  placement, `aspect-ratio`, percentages and mixed `calc()` sizes are laid out (their M1/M2
  check lines are gone in such a window).
- Tests: every `desktop-test-dvui` script and the window suite also run under
  `SHP_LAYOUT=css` (goldens in `tests/desktop/goldens/css/`); `expect layouts N` in scripts.

### Desktop: Tailwind (styling M2)

- Tailwind v4 through the general CSS path (docs/gpu/styling-css.md, M2): Tailwind's CLI turns
  the classes in `.roc` files into CSS, the app compiles it in (`import "tw.css" as tw : Str`,
  `Dvui.stylesheet(tw)`), and the engine cascades it like any sheet. Example:
  `examples/desktop/tailwind/` (todos; `todos.html` has the same classes on the web).
- `packages/dvui/shpadoinkle.css`: a Tailwind preset mapping colours to the theme roles
  (`bg-primary`, `text-muted`, `border-border`, ...), so theme switches keep working.
- `scripts/tailwind.sh`: the pinned Tailwind CLI v4.3.5, downloaded on first use into
  `tools/tailwind/` with a SHA-256 check (Linux, macOS, Windows). `zig build tailwind`
  regenerates the examples' `tw.css`, `zig build tailwind-check` checks they are current. The
  release SDK ships the script, the preset and the example.
- `File.follow_text!`: a file's text now and after every change (the dev loop: `tailwindcss
  --watch` plus `Dvui.stylesheet_of`, no restart).
- Engine: `color-mix()` (every space, hue methods, premultiplied alpha; theme roles and
  `currentcolor` mixed with `transparent`), `lab()`, `lch()`, `color()`, `calc(infinity)`,
  logical border styles, vendor values dropped silently, same-colour shadow layers merged and
  shadow spread drawn, `accent-color` (a checked checkbox), `group-hover:` (a hover restyles
  the group's subtree), `-webkit-line-clamp` reported.
- Changed: a CSS `font-size` is the em size, drawn at DVUI's cap-height size (x0.729), and a
  CSS `line-height` is converted the same way, so text matches a browser's; a `label` matches
  only `p` and `span` (not `b`, `small`, `h1`), and `separator` no longer matches `hr`; a
  checkbox, slider or toggle ignores `background-color` and `border` (as a native `<input>`).

### Desktop: CSS engine (styling M1)

- A CSS engine in the desktop host (docs/gpu/styling-css.md). `Dvui.stylesheet(css)` and
  `Dvui.stylesheet_of(|m| ...)` attach sheets to a window. `Dvui.class` names are their hooks.
  `Dvui.style("padding: 8px; gap: 4px")` takes inline CSS from a string literal, with
  interpolation, and `style_of` takes it from the model. A string literal is now a `Style`
  (`Style.from_quote`), and `Style.css(text)` builds one from a non-literal string.
- Supported: selectors (tags or HTML names, classes, ids, attributes, state and structural
  pseudo-classes, `:is`/`:where`/`:not`, combinators), the cascade with `@layer` and
  `!important`, nesting, `@media` (width, scheme, reduced motion), `@supports`, `@property`,
  custom properties with theme roles as `--shp-*`, `calc()`, and colours including oklch. Paint
  properties go to DVUI. Box and flex properties go to today's layout.
- Check lines fire only when unsupported CSS wins on a node, or when a Tailwind-like class is
  in no stylesheet. Script command `cascade SEL` and `expect restyles N` were added.
- **Deprecated**: the typed look props (`bg`, `fg`, `pad*`, `radius`, `border`, `shadow`,
  `opacity`, `font_size`, `weight`, `italic`, `hover`/`pressed`/`focused`/`disabled`,
  `styled`, `styled_of`, `style_if`) and `Style`'s typed fields. They keep working, as inline
  declarations through the engine, and **will be removed in a later release**. Use `class` with
  a stylesheet, or CSS strings.

### Desktop: subscriptions, widgets 3

- Window subscriptions `Dvui.on_window_focus`, `on_appearance` (scheme, reduced motion, scale)
  and `on_quit` (`System` or `LastWindow`; runs before the exit, cannot veto). Each sends only
  on a change, so idle CPU stays 0.
- Motion: `Dvui.transition(ms)` eases colors and opacity between model or state changes;
  `Dvui.animate(Fade | Vertical | Horizontal, ms, props, children)` enters its children, as do
  dialogs and expander bodies with `transition`. Frames run only while something moves.
  Reduced motion (`SHP_REDUCED_MOTION=1`, driver `motion reduce`) makes them instant.
- Widgets: `tree_view` (keyed, culled, host or model expansion, `on_expand`, selection),
  `color_picker`, `range_slider` (two knobs), `toggle_switch`, `image_of`; flow `justify`
  End/Between/Evenly; table `resizable` columns (host widths, or `column_widths(lens)`) and
  `col_align`.
- Drivers: script `resize`, `window_focus`, `motion`, `quit`, `frames`, `range`,
  `expect transitions`; window input `window_focus`, `motion`, `range`. A scripted window run
  starts focused.

### Desktop: Wayland decorations

- The window host now runs natively on Wayland by default, including GNOME (before: XWayland).
  Decorations come from the compositor where it offers xdg-decoration (KDE, wlroots compositors,
  Hyprland, COSMIC). Otherwise (GNOME, Weston) the host draws a title bar and frame in DVUI, in the
  window's own theme, with minimize, maximize or restore, and close. Drag the bar to move, drag
  the edges to resize, right-click for the window menu. Close goes through `on_close` as any close
  does. Child OS windows get the same bar, and `size` stays the content's size. No libdecor or GTK
  is needed; the release host grows by 32 KB.
- `SHP_DECOR=app|server|libdecor|none` overrides the choice. With libdecor, the host first undoes
  the VS Code snap's GSettings environment. That environment, not GNOME, made the GTK plugin abort
  (`GLib-GIO-ERROR ... 'antialiasing'`).
- Window driver: `decor minimize|maximize|close [SEL]`, `expect decor`, `expect maximized`, and
  `expect hit X Y RESULT`. `desktop-test-window` and `desktop-release-smoke` check the bar on
  Wayland.
- `SHP_LOG_WINDOW=1` prints window and pointer events as `[win]` lines. Two checks use it for what
  a script cannot do: `tests/desktop/manual/decor.sh`, a guided check of about a minute (move,
  resize, minimize and restore, maximize and restore, close), and
  `tests/desktop/window/realinput.py`, which drives your real pointer through `/dev/uinput`
  (opt-in: `SHP_REAL_INPUT=1`; its dry run is part of `desktop-test-window`).

### Desktop: embedded assets, accessibility

- **Breaking: images and fonts are compiled into the app.** `Dvui.image` takes an `Asset`
  instead of a path, and `Dvui.font_face`/`font_face_variant` take an `Asset` instead of a font
  file path. The host no longer reads images or fonts from the file system (no working-directory
  or next-to-the-executable lookup). New `dvui.Asset` (`Asset.from_bytes(name, bytes)`, with the
  bytes from Roc's file import, `import "assets/logo.png" as logo_png : List(U8)`) and
  `pf.Desktop.add_assets!` (called in `init!`; a task may add more, the same name replaces).
  Migration: import the file, make an `Asset`, add it in `init!`, pass it to `image`/`font_face`
  (see `examples/desktop/widgets.roc`). A missing asset is a check line, as an unreadable file was.
  `pf.File` (the user's documents) is unchanged.
- `scripts/package-desktop.sh app` no longer ships an `assets/` folder next to the binary (the
  launcher icon still comes from `APP_ICON` or the app's `assets/icon.png`/`dot.png`).
- **Accessibility: AccessKit in the window host** (on by default, `-Daccesskit=false` to leave it
  out; +1.9 MB in a stripped window executable). Screen readers see the widgets over AT-SPI: roles,
  names (a widget's text, `Dvui.a11y`, a `field`'s caption, the window's title), values, checked,
  selected, modal and focus states, and can press buttons. A radio group takes its `a11y` name. The
  release SDK carries `libaccesskit.a` and Zig's `libunwind.a`. New check: `desktop-test-window`
  runs `tests/desktop/apps/a11y.roc` against AT-SPI (`tests/desktop/a11y/atspi.py`).

### Web: `pf.Task` and `pf.WebSocket` (phase 18, part 2)

- `pf.Task` on the block platform, with the desktop's API and rules: `spawn!`, `await!`,
  `all!`, `race!`, `timeout!`, `scope!`. A child is a JSPI task of its own, owned by the current
  scope of the task that spawned it; a scope ends by canceling its children that still run,
  waiting for them, closing its connections and applying its defers last first. Canceling a
  task cancels its descendants; a race loser, a timed-out body and the siblings of a failed
  `all!` child are canceled, and their writes are dropped. App code that uses `Task` compiles
  for both platforms unchanged.
- `pf.WebSocket` over the browser's `WebSocket`, with the desktop's API: `connect!`, `send!`,
  `receive!`, `receive_within!`, `close!`, `buffered_amount!`, `ops`, `connector`. A connection
  is owned by its scope and closes when the scope ends. A browser cannot send Pings or Pongs
  (`ping!`/`pong!` give `Network("not in a browser: ...")`, and `ops` has no `Ping`/`Pong`),
  close with a code other than 1000 or 3000 to 4999 (`InvalidClose`; a scope end closes with
  1000 "scope ended", not 1001), or send extra headers; a relative URL is resolved against
  the page.
- Rules closed on the web: the `Io` calls that do not wait (`now!`, `print!`, `cancel!`,
  `latest!`, the task error, `send!`) no longer suspend the task (R1, a plain `js_io` import);
  a canceled task that reads through a removed `each` item ends quietly there instead of
  being reported as a failure (R9, in part); errors name the task path (`app.taskFailures`, R12); `yield!` returns at once
  while the turn has 8 ms of budget (R13); at most 10,000 live tasks, and a canceled task that
  waits 100 more times is abandoned (R15); a crash in a child cancels its tree from the root.
- Fix: `when!` now wakes after a task's write that changes no DOM.
- Examples `examples/structured.roc` and `examples/sockets.roc` with browser tests, and
  `examples/chat.roc`, the task code of `examples/desktop/chat.roc` unchanged under an `Html`
  view. The dev server has WebSocket routes (`/ws/echo`, `/ws/chat`, `/ws/presence`, `/ws/log`,
  `/ws/kick`) and `/api/history`.
- Size at `--opt=size`: an app without tasks does not grow; an app with `Io` or `Await` tasks
  grows by about 250 B (`js_io`).
- Effect on apps: none required. An app that builds its own page must use this `runtime.js`
  with this host (the new `js_io` import).

### Web: `Io` tasks and task handlers in `Html` (phase 18, part)

- `Html.on_click_run`, `on_click_latest`, `on_input_latest` and `on_submit_run`, with the same
  types and meaning as in `Dvui`: the handler writes its pending state at once, then starts an
  `Io` task owned by the element's block; `latest` cancels the running task under its key first.
  `Html.on_submit` (pure) is new too: the submit of a `form`, which no longer loads a page; it
  gets the value of the form's first text field.
- `Html.task`, `task_of` and `load` (core task nodes) run on the web.
- The block platform runs `Io` tasks over JSPI (the runtime's task runner): `write!` applies at
  once and the DOM shows it after the task's next wait; `read!`, `when!`, `sleep!`, `yield!`,
  `request!`/`get_text!`, `now!`, `defer!` (applied at the task's end, also when canceled),
  `io.run!`/`io.latest!`/`io.cancel!`, `ctx.run!`/`ctx.latest!`/`ctx.cancel!`. Cancellation
  aborts the task's fetch or timer and gives `Err(Canceled)`; a canceled task's writes and
  starts are dropped. A task that ends with an error other than `Canceled` is reported in
  `app.taskErrors` and the console. Desktop-only kinds (stdin, files, processes) answer
  status 3 (`not on the web`).
- Example `examples/search.roc` (search as you type, a form, a panel with a task node, per-row
  tasks, a restartable click) and its browser test `tests/e2e/search_test.roc`; the dev server
  answers `/search` and `/signup`.
- Size: an app that uses none of this grows by at most 0.5 KB at `--opt=size` (release host).
- Effect on apps: none required. An app that builds its own page must use this `runtime.js`
  with this host (the `js_wait` import has one more argument).

### Desktop platform: files, processes, timers, errors users see, release (batch 3C)

- New platform modules: `pf.File` (read, atomic write, list, watch, the system's file choosers,
  the app's data directory), `pf.Process` (`run!`, `spawn!`), `pf.Timer` (`every!` without
  drift, `debounce!`, `monotonic!`), `pf.Clipboard`, `pf.Desktop` (`open!`, `notify!`, `env!`).
- `core.Io`: `Io.restrict` (an `Io` limited to groups of operations) and `Request.max_bytes`.
  `Dvui.task_or` writes a task node's error into the model.
- Errors users can see: a log file (`~/.local/state/<app>/log`) and a crash report on a fatal
  error; task paths named by the nearest `Dvui.id`; `--shp-trace=FILE.json` (Perfetto); with
  `--shp-check` a task stuck in a loop with no host call is stopped after 5 s.
- Tests: `monkey` and `--shp-monkey` (random events with the checks after each); script lines
  for virtual files, children, choosers, the clipboard and environment variables.
- Release path B: `scripts/package-desktop.sh sdk` makes an SDK archive whose platform carries
  a prebuilt host, so `roc build app.roc` alone makes the executable; `app` packages one app.
  `scripts/api-check.sh` checks an earlier release's examples. `SECURITY.md`.
- `SHP_CA_FILE` may be a relative path.
- Effect on apps: none required. Breaking in this batch elsewhere: `Dvui.icon` takes a typed
  icon name (area B), found by `scripts/api-check.sh HEAD`.

### Roc nightly 2026-11-15-f25da45

The compiler pin moves from nightly `2026-11-18-a520eed` to the older `2026-11-15-f25da45` (`.roc-version`; every package and platform header: `roc: "nightly-2026-11-15-f25da45"`; `scripts/fetch-tools.sh` follows `.roc-version`). a520eed has regressions that f25da45 does not have (docs/gpu/roc-compiler-bugs.md, bugs 1 to 5). Effect on apps: use nightly f25da45; a520eed prints a `roc version mismatch` warning. With f25da45:

- `examples/tasks.roc` and `tests/e2e/task_logic_test.roc` build at `--opt=speed` again (the known issue of 0.0.1 is gone), and their browser tests pass.
- Web apps are smaller at `--opt=size`: 24 apps, 4,299,760 B to 2,502,823 B (-41.8%; counter 136,767 B to 80,244 B). The Shpadoinkle browser suite passes on the size builds too (39/39).
- `zig build test`, both browser suites (Shpadoinkle 39/39, Joy 28/28), `zig build release` and every desktop step pass.

### Release names

The bundles have release names. Directories and the aliases in app headers do not change (Roc aliases cannot contain `-`).

| Release name | Was | Directory | Header alias |
|---|---|---|---|
| `shpadoinkle` | core | `packages/core/` | `core` |
| `shpadoinkle-html` | html | `packages/html/` | `html` |
| `shpadoinkle-signals` | platform | `platforms/shpadoinkle/` | `pf` |
| `shpadoinkle-signals-check` | check (platform with the check host) | `platforms/shpadoinkle/` | `pf` |

`scripts/release.sh` (`zig build release`) writes these names in `dist/<version>/urls.txt` (one line per bundle: name, then URL) and in the comment of `dist/<version>/header.roc`. A bundle file is still named by the hash of its content. Effect on apps: none; scripts that read `urls.txt` use the new keys.

## 0.0.1

The first release of the Shpadoinkle block platform. It ships as three Roc packages, one for each layer of [docs/SHPADOINKLE_LAYERS_AND_TEMPLATES.md](docs/SHPADOINKLE_LAYERS_AND_TEMPLATES.md) (3.1). Roc nightly `2026-11-18-a520eed`, target `wasm32`. Every package and the platform pin it in their header (`roc: "nightly-2026-11-18-a520eed"`).

| Bundle | Layer | Depends on | Content |
|---|---|---|---|
| platform | 1, block runtime | core | Template lowering, hosted effects, release host, `www/runtime.js` |
| platform (check) | 1, block runtime | core | The same with the check host: render law check after each update, quiet and shape promise checks, leak and copy counters. For development and tests |
| core | 2, core | none | `View`, `Lift`, `Lens`, `Ctx`, `Await`, `Out`, `Attr`, `TestHost` |
| html | 3, HTML frontend | core | `Html` |

### Changes from the repository state before the release

| Change | Effect on apps |
|---|---|
| The package `package/core.roc` is split in `packages/core/` (layer 2) and `packages/html/` (layer 3) | Header: `core: ".../packages/core/main.roc"` and `html: ".../packages/html/main.roc"` replace `shp: ".../package/core.roc"` |
| The view type is `View(s)` in module `core.View`. `Html` is a namespace of functions (`Html :: [].{ ... }`) that build `View` values | `view : View(Model)` and `import core.View`. `import html.Html exposing [...]` and `Html.el(...)` do not change. `Html.Sel` is an alias of `Lift.Sel` |
| Typed lifting (`focus`, `focus_keyed`, `each`, `each_sel`, `focus_try`, `Zoom`, `lift`) is in `core.Lift`. `Html` calls it | None |
| The static render is `View.render`. `Html.render` calls it | None |
| The platform depends only on `core`. Its template expects use core constructors | None |
| Layout: the block platform is in `platforms/shpadoinkle/`, the packages in `packages/`, the examples in `examples/`, the tests in `tests/`. The Joy fork, `Cont` and the Joy calculator are reference code in `reference/` | Paths in app headers |
| Roc nightly 2026-11-18. The browser tests use basic-cli 0.32.0, roc-spec 0.7.1 and roc-playwright 0.15.1 | None |
| New allocator (`hostlib/alloc.zig`), ported from roc-cloudflare-workers: 4 KB units with segment tables, one size class per page, best fit for large blocks, free runs joined at each free, empty pages reused at once, in-place growth of large blocks, a heap of up to 4 GiB. The release block host has no block header; the check host and the Joy host keep the 16-byte header. Tests: `tests/alloc/alloc_test.mjs` (in `zig build test`) | About 5.9 KB more code per app. Less memory: heap over peak live data 1.28 against 2.24 (random churn), 1.56 against 10.0 (phase change), 1.39 against 2.43 (js-framework-benchmark pattern), 1.02 against 3.01 (a list grown by realloc, which the old allocator never reused). js-framework-benchmark times are the same within noise |
| `scripts/release.sh` and `zig build release` make the bundles | |
| Shared state with composables ([docs/SHPADOINKLE_SHARED_STATE.md](docs/SHPADOINKLE_SHARED_STATE.md)): `Lens.Shared`, `Lens.shared`, `Lens.with_shared`, `Html.focus_shared`, `Html.focus_with`, `Html.each_shared`, `Html.each_with` (also in `core.Lift`). Example `examples/shared/` with its browser test | New API only |
| `View.EachSel(keys, sel, item)` is `View.EachBy(kind, keys, watch, item)`: kind 0 is a selection, kind 1 the fingerprint of the shared state. The host and the check host refresh all items of an `each_shared` when the fingerprint changes | Only code that matches on `View` variants |

### Code size

With the new allocator, release host, `--opt=speed`, nightly 2026-11-18, bytes:

| App | Old allocator | New allocator |
|---|---|---|
| counter | 58,717 | 64,586 |
| todomvc | 160,787 | 166,655 |
| jsbench | 75,741 | 81,609 |
| shared | 81,855 | 87,725 |
| Sum of 23 examples (without `tasks`) | 2,219,392 | 2,354,397 |
| Joy counter | 26,487 | 32,739 |

Before the allocator, nightly 2026-10-11:

The split does not change code size. Release host, `--opt=speed`, nightly 2026-10-11, bytes (before shared state):

| App | Before the split | After | Built from the bundles | Joy |
|---|---|---|---|---|
| counter | 78,717 | 78,717 | 78,717 | 26,760 |
| todomvc | 156,934 | 156,936 | 156,936 | 86,814 |
| jsbench | 118,557 | 118,557 | 118,557 | |
| stress | 357,046 | 357,027 | 357,027 | |
| Sum of the 22 examples | 3,309,944 | 3,309,778 | 3,309,799 | |

Shared state (`EachBy` and the host rule) then adds 241 to 2,300 bytes to each app (counter 79,511, todomvc 157,604; the sum of the 22 apps grows by 11,433 bytes). The `shared` example is 129,131 bytes.

The fixed cost over Joy is about 50 KB (counter). Most of it is the block runtime, which makes the signal updates (template compiler, keyed reconcile, refresh by scope) and the effect plumbing. Section 5.4 of the layers doc lists what can be cut later.

### Tests

| Check | Result |
|---|---|
| `roc test` of core, html, `tests/unit/` | 54 expects pass (6 for shared state in `tests/unit/SharedTests.roc`) |
| `roc test` of the platform | 19 expects pass |
| `zig build test`, nightly 2026-11-18 | Passes: Roc expects, Zig unit tests, 443 harness checks, 15 allocator tests (without `examples/tasks.roc`, see below) |
| Browser suites, nightly 2026-11-18, check host | Joy 28/28; Shpadoinkle 37/37 (without `tasks_test` and `task_logic_test`, see below). On nightly 2026-10-11: 39/39 with them |
| Browser suites on apps built from the local bundles, before shared state | Joy 28/28, Shpadoinkle 38/38 |
| `shared` example built from the local bundles | Same bytes as the in-repo build |

### Known issue

Nightly 2026-11-18-a520eed crashes (SIGSEGV in the `lambda_solve` pass) when it builds `examples/tasks.roc` and `tests/e2e/task_logic_test.roc`. Nightly 2026-10-11-7d256b9 builds both, and their tests pass there. The trigger is a recursive effectful function that takes an effectful callback and keeps a heap value (a string, tuple or record) across the recursive call, called from two `on_click_await` handlers in an `each` item. [docs/repro/roc-lambda-solve-crash.roc](docs/repro/roc-lambda-solve-crash.roc) reproduces it in 50 lines. It is a compiler bug: apps that do not have this shape build and pass.
