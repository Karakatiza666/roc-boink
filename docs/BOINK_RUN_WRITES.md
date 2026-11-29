# Boink: write sets from what a template handler did

Status: design, 2026-11-26; revised by V0f (section 12) the same day: 3.2 to 3.5 and the V1 to V3 gates follow 12. V1 (the engine) built 2026-11-27: section 14, and 3.3 as built. V2 (boink) built 2026-11-27: section 15; it changes 3.2 (two act tables stay, one report per act from a mask, 15.2). V3 (the template TodoMVC keydowns as statements) done 2026-11-27: section 16; V3d (the desktop copy) the same day. V3c (the calculator, a gate on its hole calls) done 2026-11-27: section 17. V4 (these docs: 3.4 as built, 8, 10) done 2026-11-27. Line numbers in sections 2 to 7 are at `2ac0ad4` (the design), in 13 at `c47d12f` (V3cp); R1 and V2 changed `gen.zig` and the engine since. It answers row 1 of section 2.9 of `docs/BOINK_COMPARISONS.md` (compare doc) and the row "Write labels at run time" of section 8 of `docs/BOINK_WRITES.md` (writes doc). Step prefix: V.

Evidence labels: [source] read at path:line; [measured] run here; [inferred] reasoning, not checked.

## 1. Decision

| # | Decision |
|---|---|
| 1 | boink gives each `if` arm of a template handler a write set, fixed at compile time. The generated code reports the arms that ran, through the edit report channel (`Ctx.say!` kind 10). The engine uses the union of the arms that ran, and the statements outside any arm, in place of the handler's static set |
| 2 | Never wrong: the static set stays the upper bound. A handler act narrows only when its opening report (the base report, `arm 1`) arrived. A missing, unknown or malformed report gives the static set of that act |
| 3 | A write of an equal value counts as a write. No value compare in this phase (section 5) |
| 4 | One mechanism with H1 and the task writes doc: an arm is a set id made at load. A run with one arm uses that id with no join |
| 5 | L3 gets nothing new. Its handlers are opaque Roc; a user report would be a promise (section 6) |

Effect: a key that changes nothing wakes nothing. In the compare doc 2.4.1 sample, a keydown that is not Enter wakes `draft todos next` today (about 2n + 3 hole calls for n shown todos, with a keys call) and 0 after [inferred, from `boink explain` below].

## 2. What exists today

The state at `2ac0ad4`, before V and R1 (the line numbers are at that commit). As built since: 14.1, 15.1, `docs/BOINK_HANDLER_BODIES.md` 9.1.

| Fact | Where |
|---|---|
| Statement forms: `path = expr`, `model = expr`, `drop(x)`, `select`, an effect call `f!(...)`, `if c { } else { }` (with `else if`). There is no `match` statement | [source] `zig/boink/src/gen.zig:310-317` (`Stmt`), `:788-834` (`parseStmt`); `docs/TEMPLATES_DESIGN.md:198-210` |
| The static write set is the union over all statements, both arms of each `if` included. `model = ...` is all. A component handler is all | [source] `gen.zig:1832-1844` (`writeSet`), `:2136-2148` (`written`) |
| Edit statements already report only when their arm runs: "No report: the list did not change" | [source] `gen.zig:2327-2414` (`renderEdit`); writes doc 3.4 |
| The engine sets `DEPS` from the handler's static set after its acts. `WPATHS` (item labels) is the same static set | [source] `hostlib/engine/engine.zig:1316-1362` (`runActs`), `:1323`, `:1334`, `:1351` |
| Kind 10 reports go to `E.addEdit` while the acts run, on web and desktop | [source] `platforms/web/main.roc:115`, `platforms/web/host/host.zig:613-618`, `platforms/desktop/engine/engine.zig:593-601`, `engine.zig:1382-1414` |
| The DVUI platform drops kind 10 (its `say!` knows kinds 1 and 2 only) | [source] `platforms/dvui/main.roc:121-130` |
| Handlers of one event on one element merge into one `Handler` with several acts; their sets are OR-ed | [source] `hostlib/engine/compile.zig:1143-1176` |
| A hole with an equal value makes no DOM write; the hole call still runs | [source] `engine.zig:851-882` (`runHole`) |
| The check host calls each skipped hole after a refresh and reports a changed value | [source] `engine.zig:1692` (`verify`); writes doc 3.6 |

`boink explain .tmp/compare/tpl/Demo.boink` (the 4.1 sample with today's syntax) [measured]:

```
Demo.boink:39:21  handler  bind:value (input), no list  writes draft
Demo.boink:39:39  handler  keydown, full  writes draft todos next
Demo.boink:46:3   keys  {#each todos.keep_if(...) as todo (todo.id)}  reads todos filter
Demo.boink:47:45  hole  bind:checked  reads todos todos.done
Demo.boink:50:6   hole  text  reads all
```

The template TodoMVC is worse: its keydown is `model = add_key(event, model)`, so every key writes all [source] `examples/todomvc_tpl/TodoMvc.boink:53`. Opaque calls stay opaque: `model = create(model, 1000)` in jsbench [source] `examples/jsbench_tpl/Bench.boink:84-97`.

## 3. Design

### 3.1 Arms

| Term | Meaning |
|---|---|
| Arm | A run of a nested statement group (boink 0.16.0, R1, `docs/BOINK_HANDLER_BODIES.md` 3.2): a maximal run of leaves in one group, with only statements that open no group (locals, effects) between them. The groups are the braces of `if`, `else`, a `match` branch, `for`, `while`, a bare block; boink finds them from the tokens, not from the construct. An `else if` chain gives one arm for each branch, a `match` one for each branch that writes. Before R1: the `then` or the `else` block of one `if` |
| Arm set | The places written by the leaves of the run. Computed as `writeSet` is. `model = ...` in a run gives all |
| Base set | The places written by the runs of the body's own group (they run whenever the act runs) |
| Reporting act | An act with at least one arm. boink numbers the arms 0 to 57 in source order. More than 58 arms: no reports, the static set |
| Static set | Base set union all arm sets. It is the set boink emits today; it does not change |

Arms with no write report nothing: absence of an arm report is "this arm did not run, or wrote nothing". Only the opener must arrive.

### 3.2 What boink writes

This is the design. As built (V2, 15.1 and 15.2): two act tables stay (the pure table and the table with a `Ctx`), and each act sends one `arm <mask>` report from a `var $boink_a` mask, not one report line per arm. The op tokens and `boink explain` rows are as below. `docs/TEMPLATES_DESIGN.md` 4.5 has the built form.

For the 4.1 keydown (`if event == "Enter" and !draft.is_empty() { todos = todos.append(...); next = next + 1; draft = "" }`):

```roc
# one act table per module; every act gets the Ctx (12.3); sketch of the keydown act
boink_acts! = |boink_i, m, env, d, ev, boink_ctx|
	match boink_i {
		1 => {
			Ctx.edit!(boink_ctx, "arm", "1")       # the base report: this act ran (bit 0)
			if ev == "Enter" and !m.draft.is_empty() {
				Ctx.edit!(boink_ctx, "arm", "2")   # arm 0 ran (bit 1)
				Ctx.edit!(boink_ctx, "append", "1")   # only when todos is a stored list (W5)
				{ ..m, todos: m.todos.append(...), next: m.next + 1, draft: "" }
			} else {
				m
			}
		}
		...
	}
```

| Op part | Content |
|---|---|
| `b` of the handler op (or the labels after the event when it has edits) | Token 0 is the static set, as today (a host or a tool that does not know `#` reads it and stays correct, 12.4). Then `#b<mask>`, the base set, then one `#<mask>` for each arm with a set, in arm order: `"7 #b0 #7"` is static 7, base empty, arm 0 mask 7. An empty base is `#b0` (an empty token means all). No `#b` token right after token 0: not a reporting act |
| Generated act | `Ctx.edit!(boink_ctx, "arm", "1")` first (the base report), then `Ctx.edit!(boink_ctx, "arm", "<2^(k+1)>")` as the first line of arm k (`"2"`, `"4"`, ...). The reports of one act OR together. At most 58 arms with a set in one act, else no reports (the static set) |
| Act table | One table per module, `boink_acts!`, and every act gets the `Ctx`: `boink_on` is `With`, the op builder makes `boink_cx(block)` for every act, no `acts_with` table and no `j` flag. An act that does not use its `Ctx` costs nothing for it (12.2, u0: +34 B for TodoMVC) |
| `boink explain` | One line for each arm: `Demo.boink:39:55  arm 0  writes draft todos next`, and `rest  writes nothing` for the base |

The strings are short literals (at most 3 bytes for the masks of the first 9 arms), so they are small strings with no heap use [inferred: writes doc 3.1 states the 11-byte limit on wasm32].

### 3.3 What the engine does

| Part | Change |
|---|---|
| `compile.zig`, handler token loop | Token 0 stays the static set: `h.deps` is computed as before. As built (V1, section 14): `armTables`, a pass after the edit set (one set is made at a time), reads `#b<mask>` and the `#<mask>` tokens after it into the handler's arm tables, one record of `WIDS` (the H1 list of sets and writer lists): for each act `[count, base, arm 0, arm 1, ...]`, each entry a set id. `Handler.arms` is the record's id (0: no arms). A handler narrows only when each of its acts has a table, else it has no record. `record` keeps one of each record (a switch branch compiles again each time it shows), so `WIDS` is bounded by the distinct sets and tables of the app. No change to `Template`. (Design text before V1: one `u64` list `ARMSETS` with a table compare) |
| `engine.zig`, `runActs` | Before each act: `ARMS = 0`. After it, when the handler has arms: if bit 0 of `ARMS` is clear (no base report) or a bit is at or past the act's count, the whole event takes the static set and the edit reports are off (`EDITS = 0`); else the act's entries join the part (`joinArms`). After the acts: `DEPS = writeMask(part)`, `WPATHS = part`. No arms: the static set, as before |
| `addEdit` | One more word in its word list, before the `EDITS == 0` return: `arm <mask>` does `ARMS \|= mask` through the same number parser. A bad mask (a non-digit, more than 18 digits) or an unknown word sets bit 63, past every table: the static set (and the lists refresh in full, as before) |
| Join, before H1 | Sets are path bit sets: the join is `\|` |
| Join, with H1 | Arm sets are `u32` set ids made at load (`writeSet`). The join of the entries that ran is one new set of their paths (`joinArms`), which `record` finds when it is kept already: one arm and an empty base give that arm's id, and an arm mix that ran before gives its set again. This is the memo, for every set of the app at once (no per-handler memo) |
| `DEPS == 0` | Nothing wakes: `runHole` skips every hole (`h.deps & 0 == 0`), unlabelled holes too; keys calls are skipped (`keys_deps & DEPS`) [source] `engine.zig:851`. The walk runs, with no call |
| Edits and drop self | Unchanged. An edit report names no list: the reports apply to the eaches of the handler's one edit list (with two or more edit lists none apply, ED1); drop self still reads the key at the writer's index. With V1: "no edit report" is trusted only when the base report arrived (3.4) |
| A host that does not know `#` | It reads token 0, today's static set, and drops the `arm` word (`addEdit` returns at `EDITS == 0`; in a handler with edits, `arm` is an unknown word, so that list refreshes in full). Correct, as slow as today. Measured in 12.4 |
| Replies and tasks a handler starts | Unchanged: they keep `ACT_DEPS`, the scope or the `ctx.at(...)` place of the task writes doc (3.4 there) |

### 3.4 The never-wrong rules

As built by V1 (14.1), V2 (15.1) and checked by V3 and V3c (16, 17):

| Rule | Why it holds | Checked by |
|---|---|---|
| The static set is the upper bound | The narrowed set is the join of the base and the arms that ran, a subset of `base ∪ arms`, which is token 0 (`h.deps`) | V1 unit test `engine_arms_test.zig` |
| No base report, no narrowing | `runActs` clears `ARMS` before each act; with bit 0 clear after the act, the whole event takes the static set. A host that drops kind 10 (DVUI, a new target) never delivers `arm 1`, so it gets the static set: slower, never stale | V1 mutant "ignore bit 0" (14.2) |
| A report past the table | A bit at or past the act's count, a bad number (a non-digit, more than 18 digits) or an unknown word sets bit 63: the static set | V1 unit tests (`arm 9`, `arm 1x`, a 20-digit mask) |
| An act with no table | A handler narrows only when each of its merged acts has a table (`#b`); else it has no record and takes the static set. An act whose set is all (`model = ...` in an arm), a component, a subscription and more than 58 arms get no tokens | V1 compile test; V3 mutant "merged edit field handler with an arm-less act" (16.5) |
| A host that does not know `#` | Token 0 is the static set (12.4) | V3cp: u on the old host gives the static calls (13.2) |
| An arm that ran always sets its bit | boink writes `$boink_a = $boink_a.bitwise_or(...)` as the first line of the arm, before any leaf. `return` is the boink error `RETURN` (R1), so an act always reaches its report: a pure act returns the mask and the op's act (`boink_ab`) sends it; an act with a `Ctx` sends it at its end. An arm in a loop sets its bit once | V2 mutants "arm line dropped" and "wrong arm mask" (15.6) |
| `TestHost` ignores reports and refreshes in full | The view's handler drops the mask (`.0`), so `TestHost` and the flavors that lower the view run the act as before. It stays the reference (writes doc 3.4) | `tests/boink/arms` expects on the test host |
| The check host checks it | `verify` calls the holes that a narrowed set skipped. A wrong arm set is a "read set" broken promise, as for labels | V2 mutants on calc_tpl: render law 25/13 and 25/15 (15.6) |
| No edit report is trusted only after the base report | An act with an edit statement sends `arm 1` first (V2, with `#b` in its op); without it `runActs` sets `EDITS = 0` and the lists refresh in full | V1 mutant "no `EDITS = 0`" (14.2) |
| Several edit reports in one handler | They apply in order while a report that mounts is the last that inserts, removes or moves; else the list reconciles in full (the model has only the final list, so an earlier mount would read another row). In a handler that edits two or more lists, boink reports the edits of the first list only; the other lists reconcile in full (writes doc 3.4, ED1b). Reports on two or more `=` lists (a hand-written `Ctx.edit!`) apply to none: those lists reconcile in full (ED1) | `engine_edits_test.zig`; `examples/dvui_tpl/swap` (dvui-tpl); `index_tpl_test` `Twice` |
| Equal values count as writes | No value compare (section 5): a write of an equal value wakes its readers. Never stale, sometimes more calls (13.4) | calc_tpl: Backspace on the display `0` writes `0` again and calls its 1 reader (17.2) |

The base report also closes a latent risk of edit reports: on DVUI an `=list` handler whose reports are dropped would read as "list did not change". V0 found that the DVUI list updates (11.4), and V2 gives every act with an edit statement the base report, so the rule holds on every host. DVUI keeps the static set (Q5 not done, 15.8 row 4).

SW1 (2026-11-28): the risk was real on DVUI. Its view lowering came to put the stored mark (`"="` scope) around an each, but it writes no `#b` token and no base report (`gen.zig` `armTokens`: no reports in the view lowering), so `runActs` has no arm table and trusts "no edit report", and the DVUI platform's `say!` dropped kind 10. `rows = rows.swap(0, 1)` left the rows in place; the check reported "read set: ... a key of an each changed from 1 to 2". The DVUI platform now forwards kind 10 (`Host.edit!`, `roc_edit`, as web and desktop), so the reports reach `addEdit` and the edits apply with no keys call. The rule now holds on the view lowering because every host forwards kind 10 (writes doc 3.4), not because of a base report; `examples/dvui_tpl/swap` (`dvui-tpl`) checks it, with a mutant (`roc_edit` drops the report) that fails at its first swap.

### 3.5 Cost

| Item | Size or time |
|---|---|
| Per handler run | One `say!` for the base report, one for each arm that ran: a host call, a 3-byte compare and a short number parse. Below the cost of one hole call [inferred] |
| Generated code | 55 B per report line (the base report of a reporting act, and each arm), 43 B with a shared helper; about 4 B of op data per `#` token. One act table per module: +34 B for TodoMVC. The first report in an app with no edit statement links the engine's `addEdit`: +613 B [measured, 12.2] |
| Engine | +769 B on the web release host (E2b of 12.3); `addEdit` +168 B more in an app that reports [measured, 12.3] |
| Memory | Per handler with arms: one `WIDS` record of 1 + base + arms `u32` per act, at load, shared by equal tables; one set per arm mix reached |
| Apps with no arm | Engine growth only. Op lists and calls unchanged |

## 4. Fit with set ids (H1) and task writes

| Source of a write set | When fixed | Where kept | Run time |
|---|---|---|---|
| Handler, static (today) | Load | `Handler.deps` | `DEPS = writeMask(deps)` |
| Handler arm (this doc) | Load | `ARMSETS` (3.3) | `DEPS = arm id`, or the memo join |
| Task write (task writes doc 3.4) | Mount of the place | `Reply.deps` | `DEPS = set id` |
| Derive place (K1) | Load | the derive | `joinSets` into the write (consolidate doc 12.6) |

All four end in one `DEPS` value with the same meaning. Arms add no new kind of set, only a choice among sets at run time.

## 5. Equal values

| Option | Gain | Cost | Verdict |
|---|---|---|---|
| A. Arms only (a write is a write) | Every no-op arm: 0 calls | 3.5 | Take |
| B. Arms, and boink skips a field whose new value equals the old one (`if new != old` before each report) | Re-clicks of `filter = "all"`, `draft = ""` on an empty draft | An `!=` instance per written field type in each app; O(length) for `Str`, O(n) for a list; the act must keep the old value. The DOM already skips equal hole values (section 2), so it saves hole calls only | Reject for now. Q2 |
| C. The host compares the model before and after | Any write | The host knows no layout; O(model) per write | Rejected before (writes doc 8; task writes doc 2, J) |

## 6. L3

| Point | Text |
|---|---|
| What L3 gets | Nothing new. Its handlers are opaque `s -> s`; the library cannot see a branch. `on_edit` with `Keep` already reports no edit, but its other fields keep `.writes(...)` |
| Why not `Ctx.wrote!(labels)` for users | It would be a third promise beside `Html.scope` and `.writes`, and the user said L3 is not a priority (compare doc 2.9, row 2) |
| Templates in L3 apps | A `.boink` component in an L3 app gets arms like any template |

## 7. Alternatives rejected

| Alternative | Reason |
|---|---|
| A report per path through the act (one id for each mix of arms) | The paths grow as 2 to the power of sequential `if`s, and generated code is sequential, so a path has no single place to report from |
| One report at the end with a bit mask built in a Roc variable | Needs a value threaded through every rendered statement; more generated code than one line per arm |
| A new `say!` kind (11) for arms | Each platform needs a new hosted function and a branch in its `say!` (3 platforms). Kind 10 is already "a report while the handler runs, for the refresh after it", and web and desktop forward it |
| Absence of any report means "nothing written" (no base report) | Wrong on a host that drops kind 10: stale page |
| A second act table with a `Ctx` for the reporting acts (V0) | +1,097 B for the first act moved: LLVM inlines the moved act's helpers again in the new function (12.2) |
| Acts that return `(Model, arm mask)`, one report per act from one wrapper (r3 of 12.2) | +1,942 B for TodoMVC against +1,088 B for per-arm lines in one table: the tuple table is a second table too |
| The base set as token 0 (V0) | A host that does not know `#` read the base as the whole set and refreshed nothing (11.3) |
| Host side event filter (`if event == "Enter"` becomes a key filter, no Roc call) | Covers one condition shape and needs event code on each target. Arms cover every condition; a filter can come later as an optimisation |
| A handler that returns its write set (a new act ABI) | Changes the `Callable` layout of every handler on every host |
| Arms for subscription statements (`<boink:every>`) now | Their set travels in the op's `n` bits, not in `b` (`gen.zig:3415-3419`). Q3 |

## 8. Steps

| Step | Work | Files | Owner | Gate | Depends on |
|---|---|---|---|---|---|
| V0 | Done 2026-11-26 (`aef4126`, section 11). Probe. (a) Hand-edit the generated Roc of `examples/todomvc_tpl` with the keydown as statements and the reports of 3.2, plus a stub engine word; release sizes against today. (b) A DVUI template with `xs = xs.append(e)`: does the list update (the `=list` risk of 3.4)? | `.tmp/v0/` | desktop session | A table in this doc: bytes per arm, engine bytes, the DVUI answer | - |
| V0f | Size pass and encoding fix: where the V0 bytes go (function sizes), two encodings prototyped and measured, the `#b` token, the old-host test, size budgets (section 12). Done 2026-11-26 (`18f002a`) | `.tmp/v0f/` | design subagent | Section 12; 3.2 to 3.5 and V1 to V3 updated | V0 |
| V1 [E] | Done 2026-11-27 (`4a21c8c`, section 14). Engine of 3.3 (E2b of 12.3, from `.tmp/v0f/engine-e2b.patch`): `#b` and `#` tokens after token 0, `ARMSETS` with equal tables shared, `Handler.arms`, the `arm <mask>` word, `ARMS`, narrowed `DEPS` and `WPATHS`; "no edit report" trusted only after the base report; `freePaths` frees `ARMSETS` | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig`, an engine test | desktop session | New unit tests: an act with 2 arms, `arm 5` (base and arm 1) gives base and arm 1's sets; `arm 2` (no base report) gives the static set; `arm 9` of a 2-arm act gives the static set; `arm 1` with an empty base gives 0 and 0 hole calls; an op `"7 #5"` (no `#b`) is not a reporting act; a handler of 2 acts where one has no table gives the static set; a switch branch with arms compiled 3 times adds its table once. Mutants: ignore bit 0, the no-base test fails; skip the table compare, the branch test fails. `zig build test`; calls on every example identical (no op has `#` yet); sizes: the V1 option of 12.5 (default B: web release engine at most +1,000 B on the TodoMVC template, `addEdit` at most +200 B more in an app that reports); allocs; web; desktop; DVUI | V0f |
| V2 | Done 2026-11-27 (`c347eb9`, boink 0.17.0, section 15). boink: arm analysis; one act table per module where every act gets the `Ctx` (3.2, 12.3); `#b` and `#` tokens; `arm` report lines (a shared helper `boink_arm!(ctx, mask)` if it measures smaller); the base report also in every act with an edit statement; `boink explain` arm lines; LSP hover shows arm sets | `zig/boink/src/gen.zig`, `lsp_analyze.zig`, goldens (new `tests/boink/arms`) | boink session | `zig build boink-test`; `boink-lsp-test` (a new check that fails without the change); goldens change for the one table (byte identity is not a goal), every example builds; sizes per 12.5: a module with no reporting act within +50 B, each report line at most 60 B; mutant: drop one arm's report, the check host fails the TodoMVC e2e | V1 |
| V3 | Done 2026-11-27 (`1fabf5a`, section 16). Apps and tests: template TodoMVC keydowns as statements (12.5 option, default 2; 2f by the user decision of 12.7); a new e2e count `TODOMVC_KEY_CALLS` for a key that is not Enter; the stress template's no-op paths if any | `examples/todomvc_tpl/TodoMvc.boink`, `examples/todomvc/tests/`, `scripts/boink-e2e.sh`, `tests/e2e/alloc_limits.txt`, `perf/sizes.tsv` | desktop session (with the boink session for the `.boink` file) | A non-Enter keydown makes 0 hole calls (the input event's own calls unchanged); TodoMVC add calls equal or lower; render law; sizes: the V3 option of 12.5, split in two lines (the statement rewrite without reports, then the arms on top); allocs | V2 |
| V3d | Done 2026-11-27 (`d764c9b`, 16.6 row 1). The desktop copy `examples/desktop/todomvc_tpl/TodoMvc.boink` in V3's form, byte-identical to the web template | `examples/desktop/todomvc_tpl/` | desktop session | desktop-host, desktop-test-2, desktop-test-3 | V3 |
| V3c | Done 2026-11-27 (the V3c and V4 commit, section 17). The calculator `examples/calc_tpl` (V3cp, section 13; its keydown a `match` since R1) in a gate: `tests/e2e/calc_tpl_test.roc` compares the hole calls of each key with V2's counts | `examples/calc_tpl/`, `tests/e2e/calc_tpl_test.roc`, `tests/e2e/parts.txt`, `scripts/boink-e2e.sh` | boink session | e2e-templates, e2e-web-2; a mutant that breaks an arm fails the count | V2 |
| V4 | Done 2026-11-27 (the V3c and V4 commit). Docs: writes doc 3.4 last paragraph, 8 row, 10 row; `docs/TEMPLATES_DESIGN.md` 4.5 and 5.11; compare doc 2.1 "Write precision"; CHANGELOG | docs | either | Links and line numbers checked | V3 |

## 9. Open questions

| # | Question | Default |
|---|---|---|
| Q1 | Rename `Ctx.edit!` and kind 10 to a general "write report" (`Ctx.report!`), since it now carries `arm`? | Yes, in V1; it is internal (generated code and `on_edit`) |
| Q2 | Skip equal values (5, B) for scalar fields only? | No. Count writes; measure after V3 if a profile shows re-click writes |
| Q3 | Arms for `<boink:every>` statements? | Later, after V3; needs the sub's set in `b` |
| Q4 | Order: before H1 (join is `\|`, H1 turns it into `joinSets` with the memo) or after H1? | Before H1, after the X steps (X2b also edits the `compile.zig` token loop) |
| Q5 | DVUI forwards kind 10 (`Host.edit!`) so it gets arms and edits too? | Yes, as part of V1 if V0 (b) shows the risk; else a later DVUI row. Done for edits in SW1 (2026-11-28, end of 3.4); the view lowering still writes no arm report |
| Q6 | Rewrite the jsbench template handlers as statements so they gain (writes doc 3.4 table)? | Not here; its handlers have no no-op path |

## 10. For BOINK_CONSOLIDATE.md

Copied into `docs/BOINK_CONSOLIDATE.md` on 2026-11-26: the rows of 6.2 (V0 to V4, with V0f, V3c and V3d added there), row 9b of 6.1 and the V1 line of 12.6 (with the as-built text of 14.1: `joinArms` and `record`, no per-handler memo). All V rows there are done (V4: 2026-11-27). The blocks below are the text as proposed, kept for the record.

Rows for 6.2 (after the X3 row):

```
| V0 | Probe for run-time write sets (docs/BOINK_RUN_WRITES.md): bytes per `if` arm report and engine bytes in a hand-edited TodoMVC template; does a DVUI template list with an edit statement update when DVUI drops kind 10 | `.tmp/v0/` | A table in docs/BOINK_RUN_WRITES.md | - |
| V1 [E] | Engine: token 0 of a handler op stays the static set, `#b<mask>` the base set, `#<mask>` per arm; one app list `ARMSETS` of arm tables (equal tables shared); `arm <mask>` report word on kind 10; narrowed `DEPS` and `WPATHS`; "no edit report" trusted only after the base report (BOINK_RUN_WRITES 3.3, 3.4, 12) | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig` | Unit tests of 8 V1; mutants (ignore bit 0; no table compare); calls on every example identical; sizes per BOINK_RUN_WRITES 12.5 (default: engine at most +1,000 B); allocs; web; desktop; DVUI | V0f, X2b |
| V2 | boink: arm sets, one act table per module with the `Ctx` for every act, `#b` and `#` tokens, `arm` lines in acts, `boink explain` arm lines, LSP hover (BOINK_RUN_WRITES 3.2, 12.3). Owner: the boink session | `zig/boink/src/gen.zig`, `lsp_analyze.zig`, goldens | boink-test; boink-lsp-test; new `tests/boink/arms`; sizes per BOINK_RUN_WRITES 12.5 (no reporting act: at most +50 B per module; at most 60 B per report line); mutant (one arm unreported) fails the check host | V1 |
| V3 | Template TodoMVC keydowns as statements; e2e `TODOMVC_KEY_CALLS` (a non-Enter key: 0 hole calls) | `examples/todomvc_tpl/`, `examples/todomvc/tests/`, `scripts/boink-e2e.sh` | calls; render law; sizes per BOINK_RUN_WRITES 12.5 (rewrite and arms as two lines); allocs | V2 |
| V4 | Docs for V1 to V3: writes doc 3.4, 8, 10; TEMPLATES_DESIGN 4.5, 5.11; compare doc 2.1; CHANGELOG | docs | Links and line numbers checked | V3 |
```

Row for 6.1 (between orders 9 and 10):

```
| 9b | V0 to V4 | desktop (V0, V1, V3), boink (V2) | After X2b (same `compile.zig` token loop); before H1, which turns the arm join into `joinSets` with a memo. V0 may run early (no held file) |
```

Line for 12.6 (how it composes):

```
| V1 (arm sets, BOINK_RUN_WRITES 3.3) | The `\|` of arm sets in `runActs` becomes `joinSets` with a per-handler memo keyed by (act, arm bits); one arm and an empty base use the arm's set id with no join |
```

## 11. V0 result

Probe of 2026-11-26 on `2328ada`, in a worktree. Files: `.tmp/v0/` (`probe/` the variants, `arms_edit.py` the hand edit, `engine-sketch.patch` and `engine-sketch-slim.patch` the engine sketches, `smoke.mjs`, `out/` the wasm files). All sizes are release wasm (`roc-build-app.sh ... size ... release-ops`), host and app linked together [measured].

### 11.1 Generated code (baseline host)

| Variant | What changes | Bytes | Delta |
|---|---|---|---|
| b0 | Today's `TodoMvc.boink` (boink output; equal to `boink build`, `cmp`) | 95,259 | - |
| s1 | New-todo keydown as statements (4.1 form), no report | 95,325 | +66 vs b0 |
| k1 | s1, that act in the `Ctx` table, `run`, `arm 0`, op `b` `"0 #7"` | 97,253 | +1,928 vs s1 |
| s0 | Both keydowns as statements (also the edit field: `if Enter {..} else if Escape {..}`), no report | 97,337 | +2,078 vs b0 |
| w1n | s0, the new-todo act moved to the `Ctx` table, no report | 98,764 | +1,427 vs s0 |
| w1 | w1n with `run`, `arm 0` and `#` token | 99,538 | +774 vs w1n |
| w3n | s0, 3 acts moved to the `Ctx` table, no report | 99,140 | +1,803 vs s0 |
| w3 | w3n with 3 `run` and 4 `arm` reports and `#` tokens | 100,203 | +1,063 vs w3n |

| Cost item | Bytes | From |
|---|---|---|
| The `Ctx` table (`boink_acts_with!`, `boink_on_with`, the op builder branch) and the first act in it | about 1,430 | w1n - s0 |
| Each next act moved to the `Ctx` table | about 190 | (w3n - w1n) / 2 |
| The first report in an app (the first `Ctx.edit!` instance) | about 660 | w1 - w1n less one report line |
| Each report line (`run` or `arm k`), with its `#` token | about 58 | (w3 - w3n) - (w1 - w1n) = 2 runs + 3 arms = 289 |

The 30 to 60 B per arm of 3.5 holds. The fixed cost does not: an app with no `Ctx` handler today (the template TodoMVC) pays about 2.1 KB for its first reporting act.

### 11.2 Engine (web release host)

| Engine | b0 | w3 | Delta b0 | Delta w3 |
|---|---|---|---|---|
| Baseline | 95,259 | 100,203 | - | - |
| Sketch 1: `act_arms` and `arms` slices in `Template`, `RAN`, `ARMS`, `run` and `arm` words, narrowed `DEPS` and `WPATHS` | 96,540 | 101,703 | +1,281 | +1,500 |
| Sketch 1, `compile.zig` part only | 96,304 | - | +1,045 | - |
| Sketch 2: one `arms` slice, an offset in `Handler` | 96,702 | 101,868 | +1,443 | +1,665 |

| Where (sketch 1, function sizes) | Bytes |
|---|---|
| The handler compile function (token loop, `setOf` calls) | +583 |
| 3 new functions (growth of the new lists) | +340 |
| `runActs` with dispatch | +246 |
| Other | +112 |

The estimate of 3.5 (+150 to +300 B) is low by a factor of 4 to 5.

### 11.3 Smoke (check host with sketch 1, then sketch 2; Chromium; hole calls of one event)

| Event | b0 today | s0 (statements, no report) | w3 (reports) | k1 (new-todo act only) |
|---|---|---|---|---|
| Key `a` in the new-todo input | 11 | 8 | 0 | 0 |
| Enter in the new-todo input (adds a todo) | 15 | 12 | 12 | 12 |
| Key `x` in an edit field | 12 | 12 | 0 | 12 |
| Escape in an edit field | 11 | 11 | 9 | 11 |
| Render law and `verify` errors | - | 0 | 0 | 0 |

| Check | Result |
|---|---|
| w3 Roc on the baseline host (a host that does not know `#`) | Broken: Enter adds no row on the page and Escape does not close the edit field. Cause: the baseline host reads token 0 (`"0"`, the base set) as the whole write set, so `DEPS` is 0 and nothing refreshes. 3.3 says "a host that ignores arms keeps today's set"; that is true only for `h.deps` in a host that parses `#` |

### 11.4 DVUI and edit statements

| Item | Result |
|---|---|
| Probe | `.tmp/v0/probe/dvui/` (`Edits.boink`: `{#each xs as x (x)}`, `xs = xs.append(...)` and `xs = []`), `zig build dvui-test` (headless) with `edits.txt` |
| Result | PASS: the list updates after `append` (1, 2, 3 labels) and after `clear` (0 labels); render law after each event |
| Cause | DVUI lowers boink's `view` (`Template.lower_checked`), not `ops`. In the view, the event has its labels (`"click =xs"`, so `EDITS` is set), but no `{#each}` has the stored mark (op 7 `"="` is only in the op spec of `ops`). No slot is `stored`, so `editsApply` is false and the each does a full keys call (`DEPS` has `xs`) |
| Bug today | None |
| Latent risk | Stale list on DVUI if (a) DVUI builds templates from `ops` (stored marks) or (b) DVUI gets an `on_edit` with an L3 `Lift.each` (stored mark), while its `say!` still drops kind 10 |

### 11.5 Changes to V1 to V3

V0f (section 12) answers rows 1 to 3.

| # | Change |
|---|---|
| 1 | Encoding: keep token 0 of `b` as the static set (today's meaning), and put the base set in its own token (for example `#b<mask>`), then the arm tokens. A host or a tool that does not know `#` then stays correct (11.3) |
| 2 | V1 size gate "+300 B" is not reachable with these sketches (+1.3 to +1.5 KB). Do a size pass first (the token loop and the new lists are 80 % of it), then set the gate from the result |
| 3 | V3 size gate "TodoMVC template at most +300 B" is not reachable: the new-todo keydown alone is about +1.9 KB of generated code plus the engine growth. Options for V2: one act table with `Ctx` for all handlers of a module that has a reporting act (no second table and op branch), or a shared report helper |
| 4 | The gain is as 1 says: a non-Enter key makes 0 hole calls (8 with statements, 11 today); the edit field's Escape goes from 11 to 9 only, because arm 0 (`todo = commit(todo)`) writes the whole item |
| 5 | Q5 (DVUI forwards kind 10): not needed for V1 (11.4). It is needed before DVUI builds templates from `ops` or gets `on_edit`; add it to the "no edit report trusted only after `run`" rule of 3.4 then |

## 12. V0f: where the bytes go, a smaller encoding, the `#b` token

Design pass of 2026-11-26 on `aef4126`, in worktrees (`.tmp/wt-v0f` for the generated code, `.tmp/wt-v0f-eng` for the engine). Files: `.tmp/v0f/` (`variants.py` makes the variants from the V0 probe, `engine-e2.patch` and `engine-e2b.patch` the engine prototypes, `fdiff.py` and `odiff.py` the function size diffs, `smoke.sh`, `out/`). Sizes are release wasm built with `--debug` and less the `name` section, so each function has a name; that is the release code plus a constant 175 B (b0 and s1 check it), so every delta below is exact [measured]. It answers 11.5 rows 1 to 3 and row V0f of `docs/BOINK_CONSOLIDATE.md`.

### 12.1 Where the V0 bytes went

The keydown act moved to the `Ctx` table (k1 - s1, +1,928 B; the same parts in s0 to w1n to w1):

| Part | Bytes | Why |
|---|---|---|
| The second act table | +930 (k1, with its 2 report lines); +1,097 (w1n, no report) | The new function is 1,297 B while the main table shrinks by 200 only: LLVM inlines the moved act's helpers (`trim`, `new_todo`, `boink_over_todos`) a second time. The `Ctx` itself is not the cost (12.2, u0) |
| The `Ctx` goes live | +263 | The host's `start` +215 and 3 effect helpers +48: an act that uses its `Ctx` makes `ctx_for` live |
| The first report in the app | +613 | The host's `roc_edit` (the engine's existing `addEdit`) is linked in. The template TodoMVC has no edit statement, so it was dead code until now. An app with an edit statement already has it |
| Report lines | 55 each | (w3 - w3n) less `roc_edit` = 392 B for 7 lines |
| Other sections | about +120 | Types, the element table, the `#` tokens in the op data |

The engine sketch 1 (object files, by symbol; +1,727 B before the link, +1,281 B linked):

| Function | Bytes | What |
|---|---|---|
| `Compiler.template` | +367 | The `arms` slice in both `Template` structs and its `toOwnedSlice` |
| `Allocator.remap`, `alignedAlloc` (new instances) | +368 | The first owned `[]u64` slice in the compiler: new generic instances |
| `Compiler.node` | +272 | The token loop |
| `host.runAct` (`runActs` inlined) | +303 | The narrowing loop, `RAN`, `ARM_N` |
| `roc_edit` (`addEdit`) | +274 | The `run` and `arm` words |
| `freeEntry` | +59 | `deinit` of the new slice |
| Other | +84 | Inlining ripple |

So 80 % of the `compile.zig` part (+1,045 linked) was the new per-template list (template, allocator instances, deinit), not the loop.

### 12.2 Encodings measured (generated code, TodoMVC, HEAD release host)

All against s0 (97,512 B: both keydowns as statements, no report, the one pure act table of today):

| Variant | What | Bytes | Delta vs s0 |
|---|---|---|---|
| u0 | All 14 acts in one table, every act gets the `Ctx` (`boink_acts!`, `boink_on` is `With`, the op builder passes `boink_cx(block)`), no report | 97,546 | +34 |
| u3 | u0 with the 7 report lines (`arm <mask>`) and the `#b` encoding | 98,600 | +1,088 |
| u3h | u3, the lines through one helper `boink_arm!(ctx, mask)` (`Ctx.edit!(ctx, "arm", mask.to_str())`) | 98,513 | +1,001 |
| r3 | The 3 reporting acts in a second pure table that returns `(Model, arm mask)`; one boxed wrapper per module sends one report per act | 99,454 | +1,942 |
| w3e | V0's w3 (a second `Ctx` table) with the `#b` encoding | 100,401 | +2,889 (w3 +23) |

u3 less u0: the table +388 (7 lines, 55 B each), `roc_edit` linked +613, op data and types +53. u3h saves 12 B per line. r3 loses: its tuple table is a second table, and the same inlining repeats (8,772 + 6,732 B against 13,796 B). One table per module removes the whole fixed cost of 11.1 except `roc_edit`, which is the engine's own code.

### 12.3 Engine prototypes (web release host)

| Engine | TodoMVC b0 | Delta | Notes |
|---|---|---|---|
| Baseline (`aef4126`) | 95,434 | - | |
| Sketch 1 of V0 | - | +1,281 | 11.2 |
| E2: one app list `ARMSETS` (`u64`, the type of `EDIT_NUMS`: no new allocator instance), `Handler.arms` an offset, no `Template` change; `arm <mask>` the only word, bit 0 the base report | 96,021 | +587 | `node` +306, `runAct` +218, inlining ripple +52, data +11 |
| E2b: E2, and a handler's entries are dropped when it does not narrow, and an equal table already in the list is used (bounded list) | 96,203 | +769 | The table compare +182 |
| E2 in an app that reports (u3) | 99,356 | +756 vs u3 | `addEdit`'s `arm` word +168 |

E2 alone grows `ARMSETS` each time a switch branch with arms compiles again (templates are freed and compiled again, `freeTemplate`), so V1 takes E2b. A size cap in place of the compare (about 10 B) also bounds memory, but a long-lived app would then stop narrowing after the cap: never wrong, silently slower. Not taken.

The mask word: the reports of one act OR together, so per-arm lines (`"1"`, `"2"`, `"4"`) and a single report with the whole mask use the same engine. A bad mask sets bit 63, which is past every table (at most 63 entries), so the act takes the static set.

### 12.4 Encoding fix and the old-host test

Token 0 of `b` stays the static set; `#b<mask>` is the base set, before the arm tokens (3.2). The test: w3e and u3 (the w3 code and the one-table code, both with the new encoding) on today's check host (HEAD engine, no `#` support, `ops` flavor, render law and `verify` on), in Chromium with `.tmp/v0/smoke.mjs` (hole calls of one event):

| Host, variant | Key `a` | Enter (adds) | Edit field key `x` | Escape | Rows after Enter, edit closed | Errors |
|---|---|---|---|---|---|---|
| HEAD, b0 (today's template) | 11 | 15 | 12 | 11 | 4, yes | 0 |
| HEAD, s0 (statements, static set) | 8 | 12 | 12 | 11 | 4, yes | 0 |
| HEAD, w3e (new encoding, reports) | 8 | 12 | 12 | 11 | 4, yes | 0 |
| HEAD, u3 (new encoding, one table) | 8 | 12 | 12 | 11 | 4, yes | 0 |
| E2, u3 | 0 | 12 | 0 | 9 | 4, yes | 0 |
| E2b, u3 | 0 | 12 | 0 | 9 | 4, yes | 0 |

A host that does not know `#` now gives exactly the static set's calls (w3e and u3 equal s0); V0's w3 on that host refreshed nothing (11.3). The engine prototypes give V0's gains.

### 12.5 Size budgets (proposal; the user decides)

The model, from 12.2 and 12.3 (release wasm, web):

| Item | Bytes | Who pays |
|---|---|---|
| Engine (E2b) | 769 | Every app on a host with V1 |
| `arm` word in `addEdit` | 168 | Every app that reports |
| `addEdit` itself linked in | 613 | An app that reports and has no edit statement (existing engine code) |
| One act table per module with the `Ctx` | 34 (TodoMVC) | Every template module, after V2 |
| A report line (the base report of a reporting act, and each arm) | 55 (43 with the helper) | Per line |
| Op data | about 5 per `#` token | Per reporting act and per arm |

V1 (engine, web release, TodoMVC template with no `#` op):

| Option | Gate | Basis |
|---|---|---|
| A | At most +800 B | E2b measured +769; no room for the "edit report only after the base report" rule or test hooks |
| B (default) | At most +1,000 B; `addEdit` at most +200 B more in an app that reports | E2b plus the edits rule and `freePaths` of `ARMSETS`, with margin |
| C | At most +650 B | E2 plus a cap (12.3): bounded memory, narrowing stops after the cap |

V2 (generated code): a module with no reporting act at most +50 B (u0: +34); each report line at most 60 B; the helper if it measures smaller in boink's real output. Goldens change for the one table.

V3 (TodoMVC template, against today's 95,259 B):

| Option | Template change | Estimate | Gate | Gain |
|---|---|---|---|---|
| 1 | The new-todo keydown only as statements (s1 form), 2 report lines | +1,770 (s1 66, table 34, lines 110, data 10, `addEdit` 613 + 168, engine 769) [inferred from the parts] | At most +1,850 B | Key `a` 11 to 0 |
| 2 (default) | Both keydowns as statements, 7 lines (u3 on E2b) | +4,100: the statement rewrite +2,078 (s0) and the arms +2,025 [measured parts] | Two lines: rewrite at most +2,100 B, arms at most +2,100 B on top of the same template without reports | Also edit field key 12 to 0, Escape 11 to 9 |
| 3 | As 2, with the edit field arms written through script helpers (one `todo = cancel(todo)` in place of two record updates) | Rewrite not measured | Arms at most +2,100 B; rewrite measured first, then set | As 2 |

Most of option 2 is the rewrite, not the arms: s0 inlines the edit field's record updates where b0 calls one script function. V3 measures the template without reports first.


User decisions (2026-11-26, relayed by session 06): V1 and V2 use the defaults above (V1 option B: engine at most +1,000 B and `addEdit` at most +200 B more in an app that reports; V2 at most +50 B per module with no reporting act and 60 B per report line) unless the user says otherwise. V3: probe V3p measures option 3 (script helpers to shrink the rewritten keydown) and reports the TodoMVC delta beside options 1 and 2; the user then picks the V3 budget.

### 12.6 Not taken

| Idea | Why not |
|---|---|
| A second act table, with or without a `Ctx` (V0, r3) | The inlining repeats in the second function: +1,097 B and more (12.1, 12.2) |
| Fold `arm` into `addEdit`'s word loop and number parser | About -100 B [inferred], but it ties arms to the edit list state (`EDITS == 0` return, `EDIT_NUMS`); not prototyped |
| A new `say!` kind so an app with no edit statement does not link `addEdit` | Rejected in 7: each platform needs a hosted function |
| Drop the base report and report in an empty `else` instead | The same number of lines for an `if`/`else if` chain, and wrong for sequential `if`s |
| A cap on `ARMSETS` in place of the table compare | 12.3 |

### 12.7 V3p: option 3

Probe of 2026-11-26 on `f115abc`, in worktrees (`.tmp/wt-v3p` the HEAD release host, `.tmp/wt-v3p-eng` the E2b engine of 12.3). Files: `.tmp/v3p/` (`make_src.py` makes the statement forms as hand edits of `TodoMvc.boink` and runs `boink emit`; `to_table.py` adds the one act table, the `arm` lines and the `#b` tokens of 12.2 u3; `build_one.sh`, `smoke.sh`, `smoke.mjs`, `out/`). Sizes are release wasm (`roc build --opt=size`, `release-ops`), host and app linked together. On master `5e74809`, b0 and the five statement forms (s1, s2, s3a, s3b, s3c) were built again and are byte-identical (`cmp`). The commits since `f115abc` change no file of the web build (boink, `packages/core` apart from `TestHost.roc`, `hostlib/engine` code, the web host), so the other numbers hold on master [measured].

Template forms of the keydowns:

| Form | New-todo keydown | Edit field keydowns |
|---|---|---|
| b0 (today) | `model = add_key(event, model)` | `todo = edit_key(event, todo)`, then `if event == "Enter" and todo.draft.trim().is_empty() { drop(todo) }` |
| s1 (option 1) | Statements: `if event == "Enter" and !draft.trim().is_empty() { todos = ...; draft = ""; next_id = ... }` | As b0 |
| s2 (option 2) | As s1 | `if event == "Enter" { todo = commit(todo) } else if event == "Escape" { todo.editing = Bool.False; todo.draft = todo.title }`, then the drop handler |
| s3a (option 3) | As s1 | `... else if event == "Escape" { todo = cancel(todo) }` with `cancel = \|t\| { ..t, editing: Bool.False, draft: t.title }` in the script, then the drop handler |
| s3b (option 3) | As s1 | One handler: `if event == "Escape" { todo = cancel(todo) } else if event == "Enter" and todo.draft.trim().is_empty() { drop(todo) } else if event == "Enter" { todo = commit(todo) }` |
| s3c | As s1 | As s3a, Escape as an inline update `todo = { ..todo, editing: Bool.False, draft: todo.title }`, no helper |

u<x> is s<x> with reports (u1 from s1, u2 from s2, u3a from s3a, ...). u2f is s3c's code with u2's arm sets: what option 2 costs if boink lowered the two field writes of the Escape arm as one item update and kept their field set. That is a lowering change in boink, not a template change.

Bytes (deltas against today's template on today's host, 96,594 B):

| Variant | Rewrite (s - b0, HEAD host) | Arms (u - s, HEAD host) | Report lines | Engine (E2b u - HEAD u) | Total (E2b u - HEAD b0) | E2b u |
|---|---|---|---|---|---|---|
| u1, option 1 | +66 | +884 | 4 | +941 | +1,891 | 98,485 |
| u2, option 2 | +2,078 | +1,080 | 7 | +942 | +4,100 | 100,694 |
| u2f, option 2 fused | +697 | +1,078 | 7 | +942 | +2,717 | 99,311 |
| u3a, option 3 | +695 | +1,056 | 7 | +941 | +2,692 | 99,286 |
| u3b, option 3, one handler | +570 | +1,022 | 6 | +940 | +2,532 | 99,126 |
| u3c, inline update | +697 | +1,056 | 7 | +941 | +2,694 | 99,288 |

| Engine part | Bytes | Who pays |
|---|---|---|
| E2b on b0 (no `#` op) | +763 (97,357 - 96,594) | Every app on a V1 host |
| The `arm` word in `addEdit` | +178 (engine column less 763) | An app that reports |

The arms column includes the fixed cost of the first report: `addEdit` linked and the `Ctx` live, about 770 B (u0b, the drop act alone with 2 lines, is +772 on b0). Then it is about 55 to 65 B per line (u2 - u1: 3 lines, +196).

Most of option 2's rewrite cost is in the Escape arm, not in the statements. s2 lowers `todo.editing = ...; todo.draft = ...` to two `boink_over_0` passes over the list, and LLVM inlines each pass. One item update, from a helper (s3a) or written inline (s3c), costs the same (2 B apart). So the helper does not cause the saving: the single update does. u2f shows that if boink fused the two field writes, option 2 would cost +2,717 B (+25 on u3a) and keep the narrow Escape.

Hole calls of one event (check host, `ops` flavor, render law and `verify` on; Chromium; `.tmp/v3p/smoke.mjs`):

| Host, variant | Key `a` | Enter (adds) | Edit key `x` | Escape | Enter (commits) | Enter, empty (drops) | Rows, title, law | Errors |
|---|---|---|---|---|---|---|---|---|
| HEAD, b0 | 11 | 15 | 12 | 11 | 11 | 7 | 3, renamed, 14/0 | 0 |
| HEAD, u2 (no `#` support) | 8 | 12 | 12 | 11 | 11 | 7 | 3, renamed, 14/0 | 0 |
| E2b, u1 | 0 | 12 | 12 | 11 | 11 | 7 | 3, renamed, 14/0 | 0 |
| E2b, u2 | 0 | 12 | 0 | 9 | 11 | 7 | 3, renamed, 14/0 | 0 |
| E2b, u2f | 0 | 12 | 0 | 9 | 11 | 7 | 3, renamed, 14/0 | 0 |
| E2b, u3a | 0 | 12 | 0 | 11 | 11 | 7 | 3, renamed, 14/0 | 0 |
| E2b, u3b | 0 | 12 | 0 | 11 | 11 | 7 | 3, renamed, 14/0 | 0 |

Escape is 9 under u2 and u2f and 11 under u3a and u3b because of the arm's write set. It is not a correctness change. `boink explain`: s2's Escape arm writes `todos.editing todos.draft` (op `b` `"162 #b0 #2 #160"`, arm mask 160), so only the holes that read those fields run. `todo = cancel(todo)` and `todo = { ..todo, ... }` write the whole item, `todos` (arm mask 2, the same as the Enter arm), so every hole of the row runs, as today (b0: 11). Under option 3 Escape loses this narrowing and gains nothing in correctness: both sets are correct upper bounds, and the render law and `verify` pass on all of them. This is the 11-to-9 gain that 11.5 row 4 and 12.5 option 2 reported. Option 3 keeps the other gains: key `a` 11 to 0 and edit key `x` 12 to 0.

How the forms read:

| Form | Reading |
|---|---|
| s2, two field statements | Says in place what Escape does, and gives the narrow set. Costs +1,383 B against s3a, from the two list passes |
| s3a, `cancel` helper | Names the action, so it pairs with `commit` and reads like it. Keeps today's two handlers (the switch, then the drop). The arm writes the whole item |
| s3b, one chain | Every key of the field is in one place, with one handler fewer, and it is the smallest. The order matters: the empty Enter (drop) must come before Enter (commit), and two arms test `"Enter"`. A reader has to see why |
| s3c, inline update | No helper, and the attribute gets long. Same bytes and set as s3a |

V3 options with these costs (the user picks; 12.5 gates beside them):

| Option | Total | 12.5 gate | Gain |
|---|---|---|---|
| 1 (u1) | +1,891 | At most +1,850: over by 41 | Key `a` 11 to 0 |
| 2 (u2) | +4,100 (rewrite 2,078, arms and engine 2,022) | Rewrite at most 2,100, arms at most 2,100: both met | Also edit key `x` 12 to 0, Escape 11 to 9 |
| 3a (u3a) | +2,692 (rewrite 695, arms and engine 1,997) | Not set | Key `a` and edit key `x` to 0; Escape stays 11 |
| 3b (u3b) | +2,532 (rewrite 570, arms and engine 1,962) | Not set | As 3a |
| 2 with a fused lowering (u2f) | +2,717, needs a boink change in V2 | Not set | As 2 |

**User decision (2026-11-26, relayed by 06): option 2f.** V3 uses option 2's template form (s2, two field statements), and V2 lowers two field writes to one list item as one item update while keeping their field write set. Gate for V3 on TodoMVC, from the measured u2f size: rewrite at most +720 B, arms and engine at most +2,040 B, total at most +2,750 B (u2f: 697, 2,020, 2,717). Before V3 is built, re-measure the hole calls (key `a` 0, edit key `x` 0, Escape 9) in a capped run, since the smoke run above predates the capped-wrapper rule.

## 13. V3cp: a second app, the keyboard calculator

Probe of 2026-11-26 on master `c47d12f`, in a worktree (`.tmp/wt-v3cp`: the app, then the E2b engine of 12.3 copied from `.tmp/wt-v3p-eng`). Plan row V3c of `docs/BOINK_CONSOLIDATE.md`. Files: `.tmp/v3cp/` (`make_src.py` makes the variants, `build_one.sh`, `queue.sh`, `smoke.sh`, `smoke.mjs`, `engine-e2b.patch`, `out/`). Sizes are release wasm (`roc build --opt=size`, `release-ops`), host and app linked together. Every build and the smoke ran as capped jobs (`flock`, `MemoryMax=16G`, `timeout 600`) [measured].

### 13.1 The app

`examples/calc_tpl/Calc.boink`, a flat model: `display : Str, acc : I64, op : [None, Add, Sub, Mul, Div], fresh : Bool, memory : I64, error : Str, history : List({ expr : Str, result : I64 })`. Holes: the display (text, and `class:fresh`), the op sign, the `M` mark (`{#if memory != 0}`), the error banner (`{#if}` and its text), the keypad (18 buttons, `class:active={op == X}` on the 4 op buttons), the history count and the history list keyed by `h.expr`.

One keydown handler on the root, an `if` chain on the key (13.3 says why it is not a `match`):

| Arm | Key | Writes | Mask |
|---|---|---|---|
| 0 | a digit | `display fresh` | 3 |
| 1 | `+ - * /` | `acc op fresh` | 14 |
| 2 | `=` or Enter, dividing by zero | `error` | 16 |
| 3 | `=` or Enter | `history acc display op fresh` | 47 |
| 4 | Backspace | `display` | 1 |
| 5 | Escape | `display acc op fresh error` (all but `history` and `memory`) | 31 |
| 6 | `m` | `memory` | 64 |
| - | any other key (Shift, arrows) | nothing | - |

Static set 127 (all 7 fields). `=` also writes `fresh`, so a digit after a result starts a new number. Each keypad button has its own `onclick` with the statements of its arm (the control); the `=` button is an `if`/`else` with arms 16 and 47. History entries are numbered (`expr` is `"<n>: <acc> <op> <display>"`) so that `h.expr` is a unique key.

Variants (`.tmp/wt-v3cp/probe_v3c/`):

| Variant | What |
|---|---|
| b0 | The keydown as `model = press(e, model)`, `press` a script function with a `match` on the key: the only way to write a `match` on the key today. Static set all, no arms possible |
| s | `Calc.boink` as written (the `if` chain), `boink emit` |
| u0 | s with V2's one act table per module (every act gets the `Ctx`, 3.2), no report |
| u | u0 with the V reports and tokens of 3.2 written by hand (V2 is not built): `arm 1` first in the keydown act and in the `=` click act, `arm <2^(k+1)>` first in each arm that writes (7 in the keydown, 2 in the `=` click: 11 lines), op `b` `"127 #b0 #3 #14 #16 #47 #1 #31 #64"` and `"63 #b0 #16 #47"` |

### 13.2 Results

Hole calls of one event (check host, `ops` flavor, render law and `verify` on; Chromium; `.tmp/v3cp/smoke.mjs`; keys sent to the root, in this order, then the same steps as clicks):

| Event | b0, HEAD | s, HEAD (static) | u, HEAD (no `#` support) | s, E2b | u, E2b (V) | Click, static | Click, V |
|---|---|---|---|---|---|---|---|
| Digit `7` | 11 | 11 | 11 | 11 | 2 | 2 | 2 |
| `+` | 11 | 11 | 11 | 11 | 6 | 6 | 6 |
| Digit `8` | 11 | 11 | 11 | 11 | 2 | 2 | 2 |
| `=` (7 + 8, 1st history row) | 13 | 13 | 13 | 13 | 11 | 16 (3rd row) | 15 |
| `/` | 13 | 13 | 13 | 13 | 6 | 6 | 6 |
| Digit `0` | 13 | 13 | 13 | 13 | 2 | 2 | 2 |
| `=` dividing by zero | 14 | 14 | 14 | 14 | 2 | 17 | 2 |
| Backspace | 14 | 14 | 14 | 14 | 1 | 1 | 1 |
| Escape | 13 | 13 | 13 | 13 | 8 | 8 | 8 |
| Digit `5` | 13 | 13 | 13 | 13 | 2 | 2 | 2 |
| `m` | 13 | 13 | 13 | 13 | 1 | 2 | 2 |
| Shift | 13 | 13 | 13 | 13 | 0 | - | - |
| ArrowLeft | 13 | 13 | 13 | 13 | 0 | - | - |
| Enter (5 = 5, 2nd row) | 15 | 15 | 15 | 15 | 13 | - | - |
| Render law (checks/fails), promises, page errors | 25/0, 0, 0 | 25/0, 0, 0 | 25/0, 0, 0 | 25/0, 0, 0 | 25/0, 0, 0 | | |

Every run ends in the same page state (display, op sign, `M`, error, history rows, active buttons are read after each event and match). With V the keydown makes the calls of the click with the same statements, except `=` dividing by zero, which is narrower than today's click (the click's `if` has arms too in u: 17 to 2). A digit wakes only the `display` text and `class:fresh` (2); Shift and the arrows wake nothing (0). A host that does not know `#` (u on HEAD) gives exactly the static calls (12.4 holds).

Bytes:

| Variant | HEAD host | E2b host |
|---|---|---|
| b0 (`match` in a script function) | 84,593 | 85,356 |
| s (the `if` chain) | 84,213 | 84,976 |
| u0 (one act table) | 84,214 | 84,977 |
| u (reports) | 86,138 | 87,079 |

| Part | Bytes |
|---|---|
| The `if` chain against the script `match` (s - b0) | -380 |
| One act table with the `Ctx` (u0 - s) | +1 |
| Reports and tokens, 11 lines (u - u0, HEAD host) | +1,924 |
| E2b on an app with no `#` op (E2b b0 - HEAD b0) | +763 |
| E2b with the `arm` word (E2b u - HEAD u) | +941 |
| **Without V (s, HEAD) to with V (u, E2b)** | **84,213 to 87,079: +2,866** |
| Today's `match` form (b0, HEAD) to with V | +2,486 |

The engine numbers equal 12.7 (+763, +941). The report lines do not: the app has no edit statement (13.4 row 3), so the first report links `addEdit` and makes the `Ctx` live, about 770 B (12.7); that leaves about 1,150 B for 11 lines, about 105 B per line, against 55 to 65 B in TodoMVC. Over V2's gate of 60 B per line (12.5). Not split by function here; V2 measures it with the shared helper `boink_arm!` (12.2 u3h).

### 13.3 `match` arms: not labelled (finding for V1 and V2)

The V design labels only `if` arms: 3.1 defines an arm as "the `then` or the `else` block of one `if`", and section 2 says "There is no `match` statement" [source]. boink agrees: `Stmt` is `write`, `model`, `drop`, `select`, `effect`, `if_` (`zig/boink/src/gen.zig:320-327`), `parseStmt` knows `if` and no other block (`:868-905`), and the grammar of `docs/TEMPLATES_DESIGN.md` 4.5 has no `match`. A `match` on the key can go only into an expression:

| Form | Write set |
|---|---|
| `model = press(e, model)`, `press` a script `match` (b0) | All fields, every key. V cannot narrow it: it is one statement with no arm |
| `display = match e { ... }` | The left side, in every branch |
| An `if`/`else if` chain on the key (s, u) | One arm set per branch: this is how the app is written |

So the plan row's "one match keydown handler" is written as an `if` chain. The engine needs nothing new: E2b reads masks and does not know which statement made an arm. What V2 (and 3.1) would need for a `match` statement:

| # | Missing | Where |
|---|---|---|
| 1 | A statement form: `match expr { pattern (if guard)? => { stmts } ... }`, the patterns and guards Roc text up to the top-level `=>` | `TEMPLATES_DESIGN.md` 4.5 grammar; `gen.zig` `Stmt` (a `match_` with the scrutinee and the branches) and `parseStmt` |
| 2 | Names bound by a pattern (`Digit(d) =>`) in scope in that branch's statements, with the clash rules of the handler parameter | `scope.zig` (the `.if_` cases at `:100`, `:258`, `:277`), `gen.zig` bindings |
| 3 | Lowering: `boink_c = { prelude; scrutinee }` as for an `if` condition, then `match boink_c { pat => { arm report; stmts } ... }` | `gen.zig` `renderStmt` (`.if_` at `:2270`) |
| 4 | Exhaustiveness: Roc requires it, and a `Str` key needs `_`. Either boink requires a `_` branch and gets an empty body (`_ => {}`; today an empty statement list is the error "This handler has no statement"), or boink adds `_ => m` when the user wrote none (a `_` after an exhaustive tag match may then be redundant: not checked) | `gen.zig` `parseStmts`, `renderStmt` |
| 5 | Every walk over statements handles the new form: `writeSet`/`written`, `needsCtx`, the edit statement checks, explain and LSP | `gen.zig` `.if_` cases at `:78`, `:1030`, `:1088`, `:1314`, `:2316`, `:2490`, `:2606`, `:3010`, `:4229`, `:4324`; `lsp_analyze.zig:874`, `:975` |
| 6 | 3.1: an arm is also each branch body of a `match`, numbered with the `if` arms in source order; the limit of 63 counts both; `boink explain` gives one line per branch | This doc 3.1, 3.2 |

The `if` chain costs nothing in calls against a `match`, and its bytes are lower here (-380 B against the script `match`); a `match` statement would read better for a key table. Whether to add it is a V2 (or later) decision; V1 is unchanged by it.

### 13.4 What V and 2f do not narrow

| # | Event | Calls with V | Why |
|---|---|---|---|
| 1 | Escape | 8 | It writes `op` (5 readers: the sign and 4 `class:active`) and `error` even when they already hold `None` and `""`. Equal values count as writes (decision 3, section 5) |
| 2 | Digit | 2 | `fresh = Bool.False` on every digit, also when it is already false: the `class:fresh` hole runs. Same rule |
| 3 | `=` | 11 (13 static) | It writes `history`, so the count and every history row run again, with a keys call. The append reads `history.len()` for the entry number, so boink does not make it an edit statement (W5); `history = history.append(e)` with an `e` that does not read `history` is one (an earlier form of the app had `edits history` in `boink explain`). Not V: V removes only the `error` and `memory` readers here |
| 4 | Operator | 6 | Correct: `op` has 5 readers, `fresh` 1, `acc` none |
| 5 | Any | - | 2f has nothing to do here: the model is flat, and no arm writes two fields of one list item. Every arm set is already a set of whole fields |

### 13.5 Other findings

| # | Finding | For |
|---|---|---|
| 1 | `{#each history as h, i (i)}` (the index as the key) passes boink, but the keys function is emitted as `boink_range(m.history, env, d).map(\|h\| boink_str(i))` with `i` unbound. Roc then crashes (SIGSEGV in `boxy_lowering`, `roc check` too) with no diagnostic, in place of an "unknown name" error. boink should bind the index in the keys function or reject an index key with an error | boink session |
| 2 | The report line cost in an app with no edit statement is about 105 B, over the 60 B gate of V2 (13.2) | V2 |
| 3 | V2 must put a report line in an `else` block that writes (the `=` click: `if` then 16, `else` 47) as well as in the `then` block; 3.2 says "the first line of arm k", which covers it | V2 |

## 14. V1 result

Built 2026-11-27 on master `c25c4a5` in a worktree, from the E2b-on-H1 probe (`.tmp/r0/engine-e2b-h1.patch`); every build and test a capped job [measured].

### 14.1 What is built

| Part | Where |
|---|---|
| `Handler.arms`: the handler's arm tables, one record of `WIDS` (0: no arms). `armTables` reads the `#b<mask>` and `#<mask>` tokens after token 0 of each act's `b`, a pass after the edit set; each entry is a set id (`writeSet`, ALL kept as `NO_SET`). An act with no `#b` token: no record, the static set. At most 63 entries per act and 128 per handler; an entry left out is past the table, so a report of it takes the static set | `hostlib/engine/compile.zig` |
| Equal tables shared: `record` gives the id of an equal record already in `WIDS`. This also covers what 3.3 called the per-handler memo (row "Join, with H1"): a join is one new set of the entries' paths (`joinArms`), so one arm with an empty base gives the arm's own id and an arm mix that ran before gives its set again. `WIDS` holds the distinct sets and tables of the app; a switch branch compiled again adds nothing (also its static, edit and reply sets, which H1 made new each time) | `compile.zig` `record`, `joinArms`, `wid` |
| `runActs`: `ARMS = 0` before each act; after it, no base report (bit 0) or a bit at or past the act's count: the static set for the event and `EDITS = 0` ("no edit report" trusted only after the base report: the lists refresh in full); else the act's entries join the part. After the acts `DEPS = writeMask(part)`, `WPATHS = part`. `WPATHS` is now set after the acts, with `DEPS` | `hostlib/engine/engine.zig` |
| `addEdit`: `arm` is the ninth word of its word list and goes through the same number parser (12.6 row 2, about -100 B against a parser of its own); `ARMS \|=` each number. A bad number or an unknown word: `EDITS = 0` and `ARMS` bit 63 (the static set) | `engine.zig` |
| `freePaths` frees the tables with `WIDS` | `compile.zig` |

Not done here: Q1 (rename `Ctx.edit!` to a report name; it touches core and boink, not the engine) and Q5 (DVUI forwards kind 10; DVUI still drops it, so it keeps the static set, as 3.4 says).

### 14.2 Tests and mutants

| Test | What |
|---|---|
| `hostlib/engine/engine_arms_test.zig` | `arm 5` calls the readers of the base and arm 1 only, as one set of both; `arm 1`, `arm 3`; `arm 2` (no base), no report, `arm 9` of a 2-arm act, `arm 1x` and a 20-digit mask: the static set; an empty base with `arm 1`: 0 hole calls; the same mix twice gives the same set; a handler with edits whose first act sends no base report has `EDITS` 0 in its second act, and with the base report not |
| `compile_html_test.zig` "arm tables" | counts, base and arm sets of `"7 #b0 #1 #6"`; `"7 #5"` (no `#b`) has no arms; a handler of 2 acts where one has no table has no arms; the template compiled three times (as a switch branch shows) keeps the same table id and the same static set id |

| Mutant | Result |
|---|---|
| Ignore bit 0 (no base check) | Killed: `arm 2` gives arm 0's hole, not the static set (engine test) |
| No table compare (`record` never finds an equal record) | Killed: the compile test gets a new table id each compile, and the engine test a new set for the same mix |
| No `EDITS = 0` on a missing base report | Killed: the second act sees the edit set (engine test) |

### 14.3 Hole calls

Check host (`ops` flavor, render law and `verify` on), Chromium, `.tmp/v3p/smoke.mjs` and `.tmp/v3cp/smoke.mjs`; the probes made by `boink gen --arm-reports` (boink 0.16.0) in `.tmp/v1/` (`mk_probe.py`: TodoMVC with both keydowns as statements, the s2 form of 12.7, which is the option 2f template; 2f's fused lowering is V2's and changes bytes, not calls; calc_tpl as on master, its keydown a `match`):

| App | Reports | Calls | Law, errors |
|---|---|---|---|
| TodoMVC s2 | on | key `a` 0, Enter 12, edit key `x` 0, Escape 9 (commit 11, drop 7) | 14/0, 0 |
| TodoMVC s2 | off | 8, 12, 12, 11 (11, 7): the static set | 14/0, 0 |
| calc_tpl keydown | on | digit 2, `+` 6, `=` 11, `=` by zero 2, Backspace 1, Escape 8, `m` 1, Shift 0 | 25/0, 0 |
| calc_tpl keydown | off | 11, 11, 13, 14, 14, 13, 13, 13: the static set | 25/0, 0 |

The counts with reports equal 8.4 and BOINK_HANDLER_BODIES 9.2 (0/12/0/9 and 2/6/11/2/1/8/1/0). With reports off (every example: no op has `#` yet) the calls are those of master: `test`, `e2e-web-1`, `e2e-web-2`, `l3-sets` (hole calls against release), `parity-web`, `desktop-host`, `desktop-test-1`, `desktop-test-2` (with the allocation gate), `desktop-test-3`, `dvui-check`, `dvui-test-engine`, `dvui-tpl` pass.

### 14.4 Bytes

Release wasm, web (`scripts/perf-record.sh sizes`, against `perf/sizes.tsv` of master):

| App | Master | V1 | Delta | Budget |
|---|---|---|---|---|
| counter | 71,496 | 72,487 | +991 | 71,616 (over by 871) |
| jsbench | 95,358 | 96,461 | +1,103 | 95,680 (over by 781) |
| todomvc | 118,071 | 119,062 | +991 | 118,656 (over by 406) |
| stress | 145,643 | 146,748 | +1,105 | 146,496 (over by 252) |
| shared | 97,955 | 98,948 | +993 | 98,304 (over by 644) |
| outer_tpl | 70,547 | 71,538 | +991 | 70,592 (over by 946) |
| widgets | 326,383 | 327,379 | +996 | 328,768 (under) |
| jsbench_tpl | 82,520 | 83,636 | +1,116 | 82,752 (over by 884) |
| todomvc_tpl | 98,991 | 99,982 | +991 | 99,328 (over by 654) |
| jsbench_tpl, speed | 101,407 | 102,633 | +1,226 | 101,760 (over by 873) |

The 12.5 option B gate holds: the engine is +991 B on the TodoMVC template with no `#` op (gate +1,000 B), and `addEdit`'s `arm` word +112 B more in an app that reports (gate +200 B; the probes with reports: calc +1,108, TodoMVC s2 +1,103 against the same code on master's host). An app with an edit statement already links `addEdit`, so it pays the `arm` word too (jsbench, stress, jsbench_tpl: +1,103 to +1,116 B). Nine of the ten `perf/sizes.tsv` budgets are over: they had 45 B (outer_tpl) to 853 B (stress) left before V1, widgets 2,385 B. The budgets are the user's decision; none was changed.

By function (outer_tpl, release built with `--debug` for the names, the same code; `.tmp/v1/fsz.py`):

| Function | Bytes | What |
|---|---|---|
| `runAct` (`runActs` inlined) | +422 | `ARMS`, the check after each act, `joinArms` inlined, `DEPS` and `WPATHS` after the acts |
| `Compiler.node` | +386 | `armTables` (inlined) and its call |
| `record` | +85 | The search for an equal record |
| `addId`, `setIds` (no longer inlined), `pathSet` | +85 | +89, +69, -73 |
| `maskOf`, other | +8 | |
| **Total** | **+986** (+991 linked) | |

Cuts taken while building: the n-ary `joinArms` in place of a `joinSets` per entry (-5 B), the search with `std.mem.eql` in place of a plain loop and `WPATHS` set once after the acts (together -70 B), the `arm` word through `addEdit`'s word list and number parser. Tried and not kept: the per-act step as a separate function (+55 B: the compiler inlined it anyway).

## 15. V2 result

Built 2026-11-27 (boink 0.17.0) on master `4a21c8c` in a worktree, every build and test a capped job [measured]. Files: `.tmp/v2/` (`mk_probe.py` makes the probes: calc_tpl and the TodoMVC template as on master, and TodoMVC s2, the 12.7 form with both keydowns as statements; `build_probes.sh`, `fdiff.py` the function size diff, `smoke.sh` with the V3cp and V3p smoke scripts, `mut/` the mutants).

### 15.1 What is built

| Part | Where |
|---|---|
| Run reports on by default. `Options.arm_reports` stays for boink's own tests; the command flag `--arm-reports` is removed (no flag turns them off) | `gen.zig`, `main.zig` |
| The arm mask: `var $boink_a = 1.U64` first in the act (bit 0, the base report), `$boink_a = $boink_a.bitwise_or(<2^(k+1)>)` as the first line of arm k. One report per act, `arm <mask>`, whatever arms ran. An arm in a loop sets its bit once | `gen.zig` `armReport`, `renderBody` |
| A pure act with arms returns `($boink_m, $boink_a)`. Then every act of the pure table returns a pair (`($boink_m, 0)`: no arm). The op's act (`boink_ab`) sends `Ctx.edit!(ctx, "arm", mask)` when the mask is not 0. The view's handler drops the mask (`.0`): `TestHost` and the flavors that lower the view run the act as before | `gen.zig` `emit`, `emitOps` |
| An act with a `Ctx` (an effect, `ctx`, an edit report) sends `Ctx.edit!(boink_ctx, "arm", $boink_a.to_str())` at its end | `gen.zig` `renderBody` |
| An act with an edit report and no arm sends the base report first (`Ctx.edit!(boink_ctx, "arm", "1")`), and its op has `#b<static>`: the engine trusts "no edit report" only after it (3.4) | `gen.zig` `runSets`, `armTokens` |
| No report: a component, a subscription, the view lowering (DVUI: no op `b`, and its host drops kind 10, Q5), a set of all, more than 58 arms | `gen.zig` `armTokens` |
| 2f: writes to distinct fields of one `{#each}` item, one after the other with only white space between them, in one run, are one `boink_over_K` with one record update. A later write may read the item only at a field that no earlier write of the group wrote, and no other template name. The write set stays the fields | `gen.zig` `fuseLen`, `renderFused` |
| `boink explain`: `arm k  writes ...` at the first leaf of each arm and `rest  writes ...` (the base) at the handler, for an act that reports (the R1 `run` rows are gone). The hover of a handler lists its `rest` and its arms; the hover of a leaf shows its arm | `gen.zig` `explainLeaves`, `explainReport`; `lsp_analyze.zig` `explainAt` |

### 15.2 Changes to the design

| # | Design | Built | Why |
|---|---|---|---|
| 1 | One act table per module, every act with the `Ctx` (3.2, 12.3) | The two tables of today: the pure table and the table with a `Ctx` for the acts that use it. A pure act with arms returns its mask | `TestHost.fire_on` is pure and runs `Pure` handlers only (it skips a `With` handler: `packages/core/TestHost.roc` `fire_on`, `Act`). With every act in a `Ctx` table, no handler of a template module with an arm would run in a `roc test` expect (`tests/boink/body_forms/app.roc` fires its keydown `match`). It is also smaller: a module with no `Ctx` act keeps the `Ctx` maker dead (host `start` +180 B on calc_tpl when every act gets the `Ctx`) and links no kind 10 `say!` path (15.3) |
| 2 | A report line per arm, `Ctx.edit!(boink_ctx, "arm", "<2^(k+1)>")`; one report at the end with a mask in a Roc variable rejected (7: "needs a value threaded through every rendered statement") | One report per act, the mask in `var $boink_a` | Since R1 an act is a Roc block with `var $boink_m`, so a second `var` needs no threading. An arm line is then a bit operation, not a host call (15.3) |
| 3 | A shared helper `boink_arm!(ctx, mask)` if smaller | Not built | LLVM inlines it: the probe gave the same bytes as the inline lines (calc_tpl 90,542 B both) |
| 4 | `run` rows (R1) | `arm k` and `rest` rows, as 3.2 says | |

### 15.3 Bytes

Release wasm (`roc build --opt=size`, `release-ops`, the V1 host of `4a21c8c`):

| Variant | calc_tpl | TodoMVC s2 | TodoMVC (master) |
|---|---|---|---|
| boink 0.16.0, no reports | 88,733 | 102,061 | 99,982 |
| 0.17.0, reports off (`Options.arm_reports`) | 88,733 | 100,682 | 99,982 |
| 0.17.0, the mask with no arm line (probe) | 89,754 | 101,266 | 100,705 |
| 0.17.0 (V2) | 89,662 | 101,339 | 100,680 |
| Reporting acts, report lines (base and arms) | 2, 11 | 3, 7 | 1, 2 |
| Probe: design 3.2 (one `Ctx` table, a line per arm) | 90,542 | 102,172 | 101,151 |
| Probe: one `Ctx` table, the mask | 90,182 | 102,060 | 101,061 |

By function (`--debug` builds of the same code, function bodies by name; Roc's hashed names paired by size; `.tmp/v2/fdiff.py`), reports off to V2:

| Part | calc_tpl | TodoMVC s2 | TodoMVC (master) |
|---|---|---|---|
| The pure act table (`boink_acts`, the op's act inlined): pairs for every act, the mask, the report call | +401 | +576 | +641 |
| A new Roc function of 400 B (the `U64` to `Str` of the mask [inferred]; the TodoMVC builds have it already) | +400 | 0 | 0 |
| Op data (`#b` and `#` tokens) | +119 | +82 | +58 |
| Host (`ArrayList.append` -27, `refreshBlock` +10) | -17 | -17 | -17 |
| Other (types, the rest) | +26 | +16 | +16 |
| Total | +929 | +657 | +698 |

| Per report line | calc_tpl | TodoMVC s2 | TodoMVC (master) | Gate (12.5) |
|---|---|---|---|---|
| An arm line (V2 less the probe with no arm line, over the arm lines) | -10 (-92 / 9) | +18 (73 / 4) | -25 (1 line) | At most 60 B: met |
| All of V2 over all lines | 84 (929 / 11) | 94 (657 / 7) | 349 (698 / 2) | |

The cost of V2 is a fixed part per module that reports (the pairs, the op's report, the mask's `to_str`): +584 B to +1,021 B with the op data. An arm then costs at most 18 B (op data: 4 to 11 B per `#` token, in the fixed part above). A module with no reporting act is unchanged (0 B; 12.5 gate: at most +50 B).

Why V3cp measured about 105 B per line (13.2, the design of 3.2, by hand): split with the same probes on calc_tpl. Every act in a `Ctx` table: +311 B (the host's `Ctx` maker `start` +180, the table +73, types and the rest). The first report: about 760 B (the kind 10 `say!` path, a 710 B Roc function, and a 400 B one, less inlining). Then each arm line 54 B (TodoMVC s2) to 61 B (calc_tpl), and each base line after the first about 100 B. So 1,924 B / 11 lines held about 1,100 B of first-report cost. V2 pays none of the first two: no `Ctx` maker (pure acts), and the pure act's report is one call from `boink_ab`.

2f (TodoMVC s2, reports off): 100,682 B against 99,982 B for the template of master: the rewrite costs +700 B (gate of 12.7: at most +720 B; u2f measured +697). Without 2f (0.16.0) it was +2,079 B (s0 in 11.1: +2,078). V3 on top: the arms +657 B (the arms and engine gate of 12.7 is +2,040 B with the engine's +991 B of 14.4: +1,648 B, met).

### 15.4 Hole calls

Check host (`ops` flavor, render law and `verify` on), Chromium, `.tmp/v3cp/smoke.mjs` and `.tmp/v3p/smoke.mjs`:

| App | Reports | Calls | Law, promises, errors |
|---|---|---|---|
| calc_tpl keydown | V2 | digit 2, `+` 6, `=` 11, `=` by zero 2, Backspace 1, Escape 8, `m` 1, Shift 0, ArrowLeft 0, Enter 13 | 25/0, 0, 0 |
| calc_tpl keydown | off | 11, 11, 13, 14, 14, 13, 13, 13, 13, 15: the static set | 25/0, 0, 0 |
| calc_tpl clicks | V2 | digit 2, `+` 6, `=` 15, `=` by zero 2, Backspace 1, Escape 8, `m` 2 | |
| TodoMVC s2 | V2 | key `a` 0, Enter 12, edit key `x` 0, Escape 9, commit 11, drop 7 | 14/0, 0, 0 |
| TodoMVC s2 | off | 8, 12, 12, 11, 11, 7 | 14/0, 0, 0 |
| TodoMVC (master) | V2 | 11, 15, 12, 11, 11, 7: as 0.16.0 (its keydowns write `model` and the whole item, and the merged edit field handler has an act with no arm, so it does not narrow; V3 rewrites them) | 14/0, 0, 0 |
| TodoMVC (master) | 0.16.0 | 11, 15, 12, 11, 11, 7 | 14/0, 0, 0 |

Every run ends in the same page state as without reports (the smoke scripts read it after each event).

### 15.5 Gates

On `4a21c8c` with the V2 change, each a capped job (16 GB, 600 s), one at a time: `zig build boink-test` (every golden regenerated, the new `tests/boink/arms` with its expects, every example `boink check`), `boink-lsp-test` (the new hover cases), `e2e-templates` (20 of 20, with the build-and-exec roc shim), `e2e-web-1`, `e2e-web-2`, `l3-sets` (the first run failed `tests/e2e/stress_test.roc` with `Leak("3 1 112240 0", "3 1 112752 0")`: that test runs the L3 app `examples/stress.roc`, which boink does not build; the second run passed), `parity-web`, `dvui-tpl`, `desktop-host`, `desktop-test-2`, `desktop-test-3`: all pass. Then rebased on `5940965` (build.zig, ci.sh and DVUI docs only): `boink-test`, `boink-lsp-test` and `sizes` again. `markup.zig` is unchanged, so `scripts/desktop.sh specs_app` was not needed.

### 15.6 Mutants

Each a capped build and test; `.tmp/v2/mut/` (`apply.py`, `run.sh`):

| Mutant | Killed by |
|---|---|
| The line of arm 1 dropped | Unit test "handler bodies (R1): leaves, runs and V's arm reports" (no `bitwise_or(4)`); calc_tpl on the check host: render law 25/13, 13 broken promises (`+` makes 0 hole calls and the op sign stays empty) |
| No `#b` token | Unit tests "handler bodies (R1)" and "V2: reports by default" (op `b`); on the check host the engine takes the static set (digit 11 calls, not 2) |
| A wrong arm mask (the bit of the next arm) | Unit test "handler bodies (R1)"; calc_tpl on the check host: render law 25/15, 15 broken promises |
| The fused 2f update writes only its first field | Unit test "V2: two field writes to one item"; the `tests/boink/arms` expect on the test host (Escape keeps the old draft: 67 of 68 passed) |

### 15.7 Sizes

`scripts/perf-record.sh sizes` on `5940965` with V2: no size over its budget. Three changed, recorded with `--update` in `perf/sizes.tsv`:

| Size | Before | V2 | Delta | Budget | Why |
|---|---|---|---|---|---|
| `web/size/jsbench_tpl.wasm` | 83,636 | 83,740 | +104 | 84,480 | Its edit acts send the base report and get `#b` (15.1) |
| `web/size/todomvc_tpl.wasm` | 99,982 | 100,680 | +698 | 100,992 | The drop keydown of the edit field reports its arm (15.3); no call is saved until V3 (15.8 row 2) |
| `web/speed/jsbench_tpl.wasm` | 102,633 | 102,753 | +120 | 103,680 | As `web/size/jsbench_tpl.wasm` |

The other 9 sizes and runtime.js are unchanged.

### 15.8 Findings and not done

| # | Item | For |
|---|---|---|
| 1 | `TestHost.fire_on` runs pure handlers only. A design that puts template acts in a `Ctx` table hides them from `roc test`; V2 keeps the pure table for that reason (15.2) | Any later step that moves acts to the `Ctx` table |
| 2 | Handlers of one event on one element merge into one handler; it narrows only when each act has a table (14.1). An act with no arm and no edit report has no `#b` token, so it blocks the narrowing of the others (the edit field of the TodoMVC template on master: `todo = edit_key(e, todo)` and the drop `if`). V3's statements give both acts arms | V3 |
| 3 | Q1 (rename `Ctx.edit!` to a report name) not done | Later |
| 4 | DVUI keeps the static set (Q5): the view lowering has no tokens and no reports, and its host is unchanged | DVUI row |
| 5 | Q3 (arms of `<boink:every>` and other subscriptions) not done: no reports there | After V3 |

## 16. V3 result

Built 2026-11-27 on master `c347eb9` (boink 0.17.0, not changed) in a worktree, every build and test a capped job (16 GB, 600 s) [measured]. Files: `.tmp/v3/` (`mk.py` makes the rewrite, `smoke.sh` with the V3p `smoke.mjs`, `mut.py` and `mut.sh` the mutants, `logs/`).

### 16.1 What changed

| Part | Change | Where |
|---|---|---|
| New-todo keydown | `model = add_key(e, model)` is now statements: `if e == "Enter" and !draft.trim().is_empty() { todos = todos.append(new_todo(next_id, draft.trim())); draft = ""; next_id = next_id + 1 }`. The script function `add_key` is removed | `examples/todomvc_tpl/TodoMvc.boink` |
| Edit field keydown | `todo = edit_key(e, todo)` is now `if e == "Enter" { todo = commit(todo) } else if e == "Escape" { todo.editing = Bool.False; todo.draft = todo.title }` (the s2 form of 12.7). The script function `edit_key` is removed. The drop keydown and the blur handler do not change | `examples/todomvc_tpl/TodoMvc.boink` |
| Hole call test | New `key_calls_test.roc`: sends each key as a keydown event alone and reads the hole calls of its update (key `a`, Enter, edit key `x`, Escape, Enter that commits, Enter on an empty draft that drops), and checks the page after each key. It compares the counts with `TODOMVC_KEY_CALLS` when that variable is set, and prints them (`key calls: ...`) | `examples/todomvc/tests/`, `tests/e2e/parts.txt` (part 1) |
| Template counts | `TODOMVC_KEY_CALLS="a 0, Enter 12, x 0, Escape 9, commit 11, drop 7"`. `TODOMVC_ADD_CALLS=15` is removed: an add now calls 12 holes, the default of `add_test.roc` (the L3 app's count) | `scripts/boink-e2e.sh`, `examples/todomvc/tests/add_test.roc` (comment) |
| Goldens | `tests/boink/todomvc` (a link to the template): `TodoMvc.roc`, `.roc.map`, `.explain.txt` regenerated | `tests/boink/todomvc/` |

`boink explain` of the template (each act now has arms, so the merged edit field handler narrows; 15.8 row 2):

| Handler | `rest` | Arms |
|---|---|---|
| New-todo keydown (33:104), writes `draft todos next_id` | nothing | arm 0: `draft todos next_id` |
| Edit field keydown, first act (48:67), writes `todos todos.editing todos.draft` | nothing | arm 0 (Enter): `todos`; arm 1 (Escape): `todos.editing todos.draft` |
| Edit field keydown, the drop act (48:200), writes `todos` | nothing | arm 0: `todos` |

The Escape arm is one item update (2f, 15.1): `boink_over_0($boink_m, env, d, |todo| { ..todo, editing: Bool.False, draft: todo.title })`. Op `b` of the edit field keydown: `"7 #b0 #7"`.

### 16.2 Hole calls

Check host (`ops` flavor, render law and `verify` on), Chromium. The smoke is `.tmp/v3p/smoke.mjs` (3 todos at the start); the test is `key_calls_test.roc` (2 todos at the start):

| Run | Key `a` | Enter (adds) | Edit key `x` | Escape | Enter (commits) | Enter, empty (drops) | Law, promises, errors |
|---|---|---|---|---|---|---|---|
| Smoke, template before V3 (capped re-measure, 12.7) | 11 | 15 | 12 | 11 | 11 | 7 | 14/0, 0, 0 |
| Smoke, template after V3 | 0 | 12 | 0 | 9 | 11 | 7 | 14/0, 0, 0 |
| `key_calls_test`, template before V3 | 11 | 15 | 12 | 11 | 11 | 7 | The test fails (`KeyCalls`) |
| `key_calls_test`, template after V3 | 0 | 12 | 0 | 9 | 11 | 7 | Pass |
| `key_calls_test`, L3 TodoMVC (`examples/todomvc`, e2e-web-1) | 6 | 12 | 10 | 9 | 9 | 7 | Pass (no counts checked) |
| `add_test` (second add, 1 todo kept) | | 15 to 12 | | | | | Pass |

The capped re-measure agrees with 12.7 and 15.4. The template now makes fewer calls than its L3 twin for key `a` and edit key `x`, the same for Enter, Escape and the drop, and 2 more for the commit (16.6 row 2). Every run ends in the same page state as before V3 (the smoke and the test read it after each key). `typed` (the input events of the new-todo field) stays 3.

### 16.3 Bytes

Release wasm (`--opt=size`, `release-ops`, `scripts/perf-record.sh sizes`):

| Size | Before V3 (record) | V3 | Delta | Budget in `perf/sizes.tsv` | Result |
|---|---|---|---|---|---|
| `web/size/todomvc_tpl.wasm` | 100,680 | 101,339 | +659 | 100,992 | Over by 347 B: `perf/sizes.tsv` not updated |

The other web sizes and runtime.js do not change. 101,339 B is the same as the V2 probe "TodoMVC s2" of 15.3, so the split of 15.3 holds:

| Line (12.5: two lines) | Bytes | Gate of 12.7 | Result |
|---|---|---|---|
| The statement rewrite, without reports (s2 at reports off, against 99,982 B, the template before V2) | +700 | At most +720 B | Met |
| The arms on top (+657 B) and the V1 engine (+991 B, 14.4) | +1,648 | At most +2,040 B | Met |
| Total | +2,348 | At most +2,750 B | Met |

The budget of `perf/sizes.tsv` (100,992 B) was set in V2 for the template before V3 and does not include the 12.7 gate. The user approved a raise to 101,376 B (the next 64 B above 101,339 B), recorded in `perf/sizes.tsv` with `1fabf5a`.

### 16.4 Gates

On `c347eb9` with the V3 change, each a capped job, one at a time: `e2e-templates` (21 of 21, with the build-and-exec roc shim), `e2e-web-1` (with the new test on the L3 app), `e2e-web-2`, `l3-sets`, `parity-web` (the todos scripts on the L3 app and on the template), `boink-test` (after the goldens of 16.1): all pass. The alloc gate of `add_test` (`boink-speed/todomvc.add`) passes. boink and the desktop copy `examples/desktop/todomvc_tpl/TodoMvc.boink` do not change, so the desktop gates were not run (16.6 row 1). Then moved to `b27b425` (`perf/sizes.tsv` host rows only; the web rows and the budget above are unchanged).

### 16.5 Mutants

Each a capped build of the template on the check host and the named tests (`.tmp/v3/mut.sh`):

| Mutant | Result |
|---|---|
| The template of HEAD (before V3) | Killed: `key_calls_test` (`a 11, Enter 15, x 12, Escape 11, commit 11, drop 7`), `add_test` (15 calls) |
| The merged edit field handler put back (`todo = edit_key(e, todo)`, an act with no arm) | Killed: `key_calls_test` (`x 12, Escape 11`) |
| Enter does not clear the new-todo draft (`draft = ""` dropped) | Killed: `key_calls_test` (`InputShouldClear`), `add_test` (`InputShouldClearForTheNextTodo`) |
| Escape does not reset the draft (`todo.draft = todo.title` dropped) | Not killed: an equivalent mutant (16.6 row 3) |

### 16.6 Findings and not done

| # | Item | For |
|---|---|---|
| 1 | `examples/desktop/todomvc_tpl/TodoMvc.boink` is a copy of the web template and is not changed: the desktop tests use it (`tests/desktop/sets/todomvc.txt` with its hole call sums, `tests/desktop/alloc_limits.txt`, the dev and mutant scripts of `scripts/desktop.sh`). Its comment "a copy of examples/todomvc_tpl/TodoMvc.boink" is now not true | **Done** in V3d (2026-11-27): the desktop copy takes V3's form and is byte-identical to the web template again; desktop sets hole calls with sets 520 to 306 (863 without), the same DOM after each of the 39 steps, alloc limits unchanged; desktop-host, desktop-test-2/3 pass |
| 2 | The commit (Enter in the edit field) calls 11 holes, the L3 app 9: `todo = commit(todo)` writes the whole item. As statements (`todo.title = todo.draft.trim(); todo.editing = Bool.False`, inside `if todo.editing`) it would write `todos.title todos.editing` only. Not done: it is outside option 2f, and it costs bytes | A later step, if wanted |
| 3 | The Escape write `todo.draft = todo.title` has no effect that a user can see: the edit field shows only while `editing`, and the double-click sets `draft` again. Before V3, `edit_key` wrote it too, and the L3 app does the same. Kept | None |
| 4 | The stress template has no keydown and no handler with a no-op path (its clicks always write), so V3 changes nothing there | None |

## 17. V3c result

Done 2026-11-27 on master `d764c9b` (boink 0.17.0, not changed) in a worktree, every build and test a capped job (16 GB, 600 s) [measured]. Plan row V3c of `docs/BOINK_CONSOLIDATE.md`. The app is the V3cp calculator (section 13); since R1 its keydown is one `match` on the key (`docs/BOINK_HANDLER_BODIES.md` 9.2), and since V2 boink gives each branch that writes an arm (15.1). V3c adds no engine or boink code: it puts the calculator's hole calls in a gate.

### 17.1 What changed

| Part | Change | Where |
|---|---|---|
| Header comment | It pointed to section 13, which describes the `if` chain of V3cp and says that a `match` gets no arms. Now it points to `docs/BOINK_HANDLER_BODIES.md` 9 and sections 15 and 17, says that each branch that writes is an arm, and names the test | `examples/calc_tpl/Calc.boink`, `examples/calc_tpl/app.roc` |
| Hole call test | New `calc_tpl_test.roc`: sends 14 keys to the root as keydown events alone (each update is one key), reads `app.stats.calls` after each, checks the page (display, error, history count, the `M` mark) at 5 points and the render law at the end. The counts are a fixed expectation in the test (calc_tpl is a template app only, so the e2e-web build and `scripts/boink-e2e.sh` give the same counts), printed as `calc key calls: ...` | `tests/e2e/calc_tpl_test.roc` |
| Gates | e2e-web part 2 (the part with less time), and `scripts/boink-e2e.sh` builds `calc_tpl.wasm` and runs the test (e2e-templates) | `tests/e2e/parts.txt`, `scripts/boink-e2e.sh` |

### 17.2 Hole calls

Check host (`ops` flavor, render law and `verify` on), Chromium, `calc_tpl_test.roc`. Keys in this order:

| Key | `7` | `+` | `8` | `=` | `/` | `0` | `=` by zero | Backspace | Escape | `5` | `m` | Shift | ArrowLeft | Enter | Law |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| V (HEAD) | 2 | 6 | 2 | 11 | 6 | 2 | 2 | 1 | 8 | 2 | 1 | 0 | 0 | 13 | ok |
| Static set (mutant 2 of 17.3) | 11 | 11 | 11 | 13 | 13 | 13 | 14 | 14 | 13 | 13 | 13 | 13 | 13 | 15 | ok |
| V2 (15.4), V3cp "u, E2b" (13.2) | 2 | 6 | 2 | 11 | 6 | 2 | 2 | 1 | 8 | 2 | 1 | 0 | 0 | 13 | 25/0 |

The counts equal 15.4 and 13.2; the static set equals the "s, E2b" column of 13.2. What V and 2f do not narrow is as 13.4: Escape 8 (equal values count as writes), a digit 2 (`fresh` is written on every digit), `=` 11 (the history append reads `history.len()`, so it is not an edit statement). V labels `match` branches as it labels `if` arms (the finding of 13.3 is closed by R1 and V2).

### 17.3 Mutants

Each a capped build of calc_tpl on the check host and `calc_tpl_test.roc` (`.tmp/v4/wt/.tmp/calc_only.sh`, a 300 s limit on the test):

| Mutant | Result |
|---|---|
| The `m` branch also writes `error` (`"m" => { memory = value(display); error = error }`: an arm write of a field it should not write, with no visible change) | Killed: `KeyCalls`, `m 2` against `m 1`. The page checks and the render law pass, so only the count assertion finds it |
| The default branch writes the model (`_ => { model = model }`: an arm with the set all, so the act gets no tokens and no reports) | Killed: `KeyCalls`, every key takes the static set (the second row of 17.2) |

### 17.4 Bytes

calc_tpl is not in `perf/sizes.tsv`, and V3c changes only comments in its code, so no size changes. The bytes with and without V are those of 15.3 (release wasm, `--opt=size`, `release-ops`, the V1 host): 88,733 B with reports off, 89,662 B with V2's reports (+929 B), and the V1 engine +1,108 B more than master's host for the same code (14.4).

### 17.5 Gates

`e2e-templates` (22 of 22, with the build-and-exec roc shim) and `e2e-web-2` (with the new test), each a capped job. `boink-test` and `l3-sets` were not run: no golden and no L3 app changed.
