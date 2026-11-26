# Boink: write sets from what a template handler did

Status: design, 2026-11-26. No source is changed. It answers row 1 of section 9 of `docs/BOINK_VS_ROC_SIGNALS.md` (compare doc) and the row "Write labels at run time" of section 8 of `docs/BOINK_WRITES.md` (writes doc). Step prefix: V.

Evidence labels: [source] read at path:line; [measured] run here; [inferred] reasoning, not checked.

## 1. Decision

| # | Decision |
|---|---|
| 1 | boink gives each `if` arm of a template handler a write set, fixed at compile time. The generated code reports the arms that ran, through the edit report channel (`Ctx.say!` kind 10). The engine uses the union of the arms that ran, and the statements outside any arm, in place of the handler's static set |
| 2 | Never wrong: the static set stays the upper bound. A handler act narrows only when its opening report (`run`) arrived. A missing, unknown or malformed report gives the static set of that act |
| 3 | A write of an equal value counts as a write. No value compare in this phase (section 5) |
| 4 | One mechanism with H1 and the task writes doc: an arm is a set id made at load. A run with one arm uses that id with no join |
| 5 | L3 gets nothing new. Its handlers are opaque Roc; a user report would be a promise (section 6) |

Effect: a key that changes nothing wakes nothing. In the compare doc 4.1 sample, a keydown that is not Enter wakes `draft todos next` today (about 2n + 3 hole calls for n shown todos, with a keys call) and 0 after [inferred, from `boink explain` below].

## 2. What exists today

| Fact | Where |
|---|---|
| Statement forms: `path = expr`, `model = expr`, `drop(x)`, `select`, an effect call `f!(...)`, `if c { } else { }` (with `else if`). There is no `match` statement | [source] `zig/boink/src/gen.zig:310-317` (`Stmt`), `:787-834` (`parseStmt`); `docs/TEMPLATES_DESIGN.md:198-210` |
| The static write set is the union over all statements, both arms of each `if` included. `model = ...` is all. A component handler is all | [source] `gen.zig:1832-1844` (`writeSet`), `:2136-2148` (`written`) |
| Edit statements already report only when their arm runs: "No report: the list did not change" | [source] `gen.zig:2327-2414` (`renderEdit`); writes doc 3.4 |
| The engine sets `DEPS` from the handler's static set after its acts. `WPATHS` (item labels) is the same static set | [source] `hostlib/engine/engine.zig:1316-1362` (`runActs`), `:1323`, `:1334`, `:1347` |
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

The template TodoMVC is worse: its keydown is `model = add_key(event, model)`, so every key writes all [source] `examples/todomvc_tpl/TodoMvc.boink:53`. Opaque calls stay opaque: `model = create(model, 1000)` in jsbench [source] `examples/jsbench_tpl/Bench.boink:88-97`.

## 3. Design

### 3.1 Arms

| Term | Meaning |
|---|---|
| Arm | The `then` or the `else` block of one `if`, at any depth. An `else if` is an `if` in an `else` arm |
| Arm set | The places written by the statements directly in the arm, not in nested `if`s (they are arms of their own). Computed as `writeSet` is today. `model = ...` in an arm gives all |
| Base set | The places written by the statements of the act that are in no arm |
| Reporting act | An act with at least one `if`. boink numbers the arms that have a set 0 to 62 in source order. More than 63 such arms: no reports, the static set (as today) |
| Static set | Base set union all arm sets. It is the set boink emits today; it does not change |

Arms with no write report nothing: absence of an arm report is "this arm did not run, or wrote nothing". Only the opener must arrive.

### 3.2 What boink writes

For the 4.1 keydown (`if event == "Enter" and !draft.is_empty() { todos = todos.append(...); next = next + 1; draft = "" }`):

```roc
# act of `keydown`, sketch of the generated arm
|boink_ctx, m, event| {
	Ctx.edit!(boink_ctx, "run", "")
	if event == "Enter" and !m.draft.is_empty() {
		Ctx.edit!(boink_ctx, "arm", "0")
		Ctx.edit!(boink_ctx, "append", "1")   # only when todos is a stored list (W5)
		{ ..m, todos: m.todos.append(...), next: m.next + 1, draft: "" }
	} else {
		m
	}
}
```

| Op part | Content |
|---|---|
| `b` of the handler op (or the labels after the event when it has edits) | The base set tokens as today, then one `#` token for each arm in arm order: `#5` is an arm whose set is mask 5 over the label table. No `#` token: not a reporting act |
| Generated act | `Ctx.edit!(boink_ctx, "run", "")` first, then `Ctx.edit!(boink_ctx, "arm", "<k>")` as the first line of each arm with a set. The act gets a `Ctx` (the `acts_with` table) |
| `boink explain` | One line for each arm: `Demo.boink:39:55  arm 0  writes draft todos next`, and `rest  writes nothing` for the base |

The strings are short literals (at most 3 bytes), so they are small strings with no heap use [inferred: writes doc 3.1 states the 11-byte limit on wasm32].

### 3.3 What the engine does

| Part | Change |
|---|---|
| `compile.zig`, handler token loop (`:1163-1166`) | A `#` token adds an arm set to a per-act table: `Arms { static, base, off, n }` and a flat list of arm sets. `h.deps` stays the OR of all, so a host or a path that ignores arms keeps today's set |
| `engine.zig`, `runActs` | Before each act k: `ARMS = 0`, `RAN = false`. After it: if act k has arms and `RAN`, its part is `base_k` joined with the arm sets of the bits in `ARMS`; else its part is `static_k`. `DEPS` and `WPATHS` are the join of the parts. A handler with no reporting act takes today's path (no new work) |
| `addEdit` word list (`:1388`) | Two more words: `run` sets `RAN`; `arm k` sets bit k of `ARMS`. `arm` with k past the act's arm count, or with no `run` before it, sets `RAN = false` (static set) |
| Join, before H1 | Sets are path bit sets: the join is `\|` |
| Join, with H1 | Arm sets are `u32` set ids made at load (`writeSet`). One arm and an empty base: `DEPS` is that id, no join. Several: `joinSets`, with a small memo per handler keyed by (act, `ARMS`), so a run makes no new set after the first run of that arm mix. Its size is bounded by the arm mixes the code reaches |
| `DEPS == 0` | Nothing wakes: `runHole` skips every hole (`h.deps & 0 == 0`), unlabelled holes too; keys calls are skipped (`keys_deps & DEPS`) [source] `engine.zig:851`. The walk runs, with no call |
| Edits and drop self | Unchanged. An edit report still names its list; drop self still reads the key at the writer's index |
| Replies and tasks a handler starts | Unchanged: they keep `ACT_DEPS`, the scope or the `ctx.at(...)` place of the task writes doc (3.4 there) |

### 3.4 The never-wrong rules

| Rule | Why it holds |
|---|---|
| The static set is the upper bound | The narrowed set is a subset of `base ∪ arms`, which is `h.deps` |
| No `run`, no narrowing | A host that drops kind 10 (DVUI today, `TestHost`, a new target) never sends `run`, so it gets the static set: slower, never stale |
| An arm that ran always reports | boink writes the report as the first line of the arm, before any statement that can return early. Statements have no `return`; an effect call does not leave the act [inferred: `parseStmt` has no early exit form] |
| `TestHost` ignores reports and refreshes in full | It stays the reference (writes doc 3.4) |
| The check host checks it | `verify` calls the holes that a narrowed set skipped. A wrong arm set is a "read set" line, as for labels [source] `engine.zig:1692` |
| A mutant fails | V2 gate: boink drops the report of one arm; the check host fails on the TodoMVC e2e |

The `run` opener also fixes a latent risk of edit reports: on DVUI an `=list` handler whose reports are dropped would read as "list did not change" [inferred from the DVUI row of section 2; V0 checks it]. Rule: the engine trusts "no edit report" only when `run` arrived in that act. A reporting act with edits always has `run`.

### 3.5 Cost

| Item | Size or time |
|---|---|
| Per handler run | One `say!` for `run`, one for each arm that ran: a host call and a word compare of at most 8 short words. Below the cost of one hole call [inferred] |
| Generated code | Per arm one call line; per reporting act the `run` line and the `Ctx` argument. About 30 to 60 B per arm in release wasm [inferred; V0 measures] |
| Engine | The `Arms` table, `ARMS`, `RAN`, the two words, the join (and the memo after H1): about +150 to +300 B per app [inferred; V0 measures] |
| Memory | One `Arms` entry per reporting act and one set per arm, at load. The memo after H1: one entry per arm mix reached |
| Apps with no arm | Engine growth only. Op lists and calls unchanged |

## 4. Fit with set ids (H1) and task writes

| Source of a write set | When fixed | Where kept | Run time |
|---|---|---|---|
| Handler, static (today) | Load | `Handler.deps` | `DEPS = writeMask(deps)` |
| Handler arm (this doc) | Load | `Arms` list | `DEPS = arm id`, or the memo join |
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
| Why not `Ctx.wrote!(labels)` for users | It would be a third promise beside `Html.scope` and `.writes`, and the user said L3 is not a priority (compare doc 9, row 2) |
| Templates in L3 apps | A `.boink` component in an L3 app gets arms like any template |

## 7. Alternatives rejected

| Alternative | Reason |
|---|---|
| A report per path through the act (one id for each mix of arms) | The paths grow as 2 to the power of sequential `if`s, and generated code is sequential, so a path has no single place to report from |
| One report at the end with a bit mask built in a Roc variable | Needs a value threaded through every rendered statement; more generated code than one line per arm |
| A new `say!` kind (11) for arms | Each platform needs a new hosted function and a branch in its `say!` (3 platforms). Kind 10 is already "a report while the handler runs, for the refresh after it", and web and desktop forward it |
| Absence of any report means "nothing written" (no `run`) | Wrong on a host that drops kind 10: stale page |
| Host side event filter (`if event == "Enter"` becomes a key filter, no Roc call) | Covers one condition shape and needs event code on each target. Arms cover every condition; a filter can come later as an optimisation |
| A handler that returns its write set (a new act ABI) | Changes the `Callable` layout of every handler on every host |
| Arms for subscription statements (`<boink:every>`) now | Their set travels in the op's `n` bits, not in `b` (`gen.zig:3415-3419`). Q3 |

## 8. Steps

| Step | Work | Files | Owner | Gate | Depends on |
|---|---|---|---|---|---|
| V0 | Probe. (a) Hand-edit the generated Roc of `examples/todomvc_tpl` with the keydown as statements and the reports of 3.2, plus a stub engine word; release sizes against today. (b) A DVUI template with `xs = xs.append(e)`: does the list update (the `=list` risk of 3.4)? | `.tmp/v0/` | desktop session | A table in this doc: bytes per arm, engine bytes, the DVUI answer | - |
| V1 [E] | Engine: `#` tokens, `Arms` table, `run` and `arm` words, `RAN` and `ARMS`, narrowed `DEPS` and `WPATHS`; "no edit report" trusted only after `run` | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig`, an engine test | desktop session | New unit tests: an act with 2 arms, arm 1 reported gives arm 1's set; no `run` gives the static set; `arm 5` of a 2-arm act gives the static set; `run` and no arm with an empty base gives 0 and 0 hole calls. Mutant: ignore `RAN`, the no-`run` test fails. `zig build test`; calls on every example identical (no op has `#` yet); sizes at most +300 B; allocs; web; desktop; DVUI | V0 |
| V2 | boink: arm analysis, `#` tokens, `run` and `arm` lines, `boink explain` arm lines, LSP hover shows arm sets | `zig/boink/src/gen.zig`, `lsp_analyze.zig`, goldens (new `tests/boink/arms`) | boink session | `zig build boink-test`; `boink-lsp-test` (a new check that fails without the change); goldens of handlers without `if` byte-identical; mutant: drop one arm's report, the check host fails the TodoMVC e2e | V1 |
| V3 | Apps and tests: template TodoMVC keydown as statements (4.1 form); a new e2e count `TODOMVC_KEY_CALLS` for a key that is not Enter; the stress template's no-op paths if any | `examples/todomvc_tpl/TodoMvc.boink`, `examples/todomvc/tests/`, `scripts/boink-e2e.sh`, `tests/e2e/alloc_limits.txt` | desktop session (with the boink session for the `.boink` file) | A non-Enter keydown makes 0 hole calls (the input event's own calls unchanged); TodoMVC add calls equal or lower; render law; sizes: TodoMVC template at most +300 B; allocs | V2 |
| V4 | Docs: writes doc 3.4 last paragraph, 8 row, 10 row; `docs/TEMPLATES_DESIGN.md` 4.5 and 5.11; compare doc 1 "Write precision"; CHANGELOG | docs | either | Links and line numbers checked | V3 |

## 9. Open questions

| # | Question | Default |
|---|---|---|
| Q1 | Rename `Ctx.edit!` and kind 10 to a general "write report" (`Ctx.report!`), since it now carries `run` and `arm`? | Yes, in V1; it is internal (generated code and `on_edit`) |
| Q2 | Skip equal values (5, B) for scalar fields only? | No. Count writes; measure after V3 if a profile shows re-click writes |
| Q3 | Arms for `<boink:every>` statements? | Later, after V3; needs the sub's set in `b` |
| Q4 | Order: before H1 (join is `\|`, H1 turns it into `joinSets` with the memo) or after H1? | Before H1, after the X steps (X2b also edits the `compile.zig` token loop) |
| Q5 | DVUI forwards kind 10 (`Host.edit!`) so it gets arms and edits too? | Yes, as part of V1 if V0 (b) shows the risk; else a later DVUI row |
| Q6 | Rewrite the jsbench template handlers as statements so they gain (writes doc 3.4 table)? | Not here; its handlers have no no-op path |

## 10. For BOINK_CONSOLIDATE.md

Rows for 6.2 (after the X3 row):

```
| V0 | Probe for run-time write sets (docs/BOINK_RUN_WRITES.md): bytes per `if` arm report and engine bytes in a hand-edited TodoMVC template; does a DVUI template list with an edit statement update when DVUI drops kind 10 | `.tmp/v0/` | A table in docs/BOINK_RUN_WRITES.md | - |
| V1 [E] | Engine: `#` arm tokens in handler ops, per-act `Arms` table, `run` and `arm` report words on kind 10, narrowed `DEPS` and `WPATHS`; "no edit report" trusted only after `run` (BOINK_RUN_WRITES 3.3, 3.4) | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig` | Unit tests of 8 V1; mutant (ignore `RAN`); calls on every example identical; sizes at most +300 B; allocs; web; desktop; DVUI | V0, X2b |
| V2 | boink: arm sets, `#` tokens, `run` and `arm` lines in acts, `boink explain` arm lines, LSP hover (BOINK_RUN_WRITES 3.2). Owner: the boink session | `zig/boink/src/gen.zig`, `lsp_analyze.zig`, goldens | boink-test; boink-lsp-test; new `tests/boink/arms`; goldens without `if` byte-identical; mutant (one arm unreported) fails the check host | V1 |
| V3 | Template TodoMVC keydown as statements; e2e `TODOMVC_KEY_CALLS` (a non-Enter key: 0 hole calls) | `examples/todomvc_tpl/`, `examples/todomvc/tests/`, `scripts/boink-e2e.sh` | calls; render law; sizes (TodoMVC template at most +300 B); allocs | V2 |
| V4 | Docs for V1 to V3: writes doc 3.4, 8, 10; TEMPLATES_DESIGN 4.5, 5.11; compare doc 1; CHANGELOG | docs | Links and line numbers checked | V3 |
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

| # | Change |
|---|---|
| 1 | Encoding: keep token 0 of `b` as the static set (today's meaning), and put the base set in its own token (for example `#b<mask>`), then the arm tokens. A host or a tool that does not know `#` then stays correct (11.3) |
| 2 | V1 size gate "+300 B" is not reachable with these sketches (+1.3 to +1.5 KB). Do a size pass first (the token loop and the new lists are 80 % of it), then set the gate from the result |
| 3 | V3 size gate "TodoMVC template at most +300 B" is not reachable: the new-todo keydown alone is about +1.9 KB of generated code plus the engine growth. Options for V2: one act table with `Ctx` for all handlers of a module that has a reporting act (no second table and op branch), or a shared report helper |
| 4 | The gain is as 1 says: a non-Enter key makes 0 hole calls (8 with statements, 11 today); the edit field's Escape goes from 11 to 9 only, because arm 0 (`todo = commit(todo)`) writes the whole item |
| 5 | Q5 (DVUI forwards kind 10): not needed for V1 (11.4). It is needed before DVUI builds templates from `ops` or gets `on_edit`; add it to the "no edit report trusted only after `run`" rule of 3.4 then |
