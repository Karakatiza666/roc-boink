# Boink: consolidate on labels; `computed`, `effect` and many places

Status: design and step plan, revision 2, 2026-11-24. Base: `739a1e4` (S1 to S4 and S6 done; S5 in flight). Revision 2 folds the boink session's review (`.tmp/design/consolidate-review.md`, findings F1 to F22), the user's answers to the questions of revision 1, and the C0 result (section 9). No code is changed by this document.

Evidence labels: [source] read in the named code or doc at path:line; [measured] section 9 or a run named in the row; [inferred] reasoning, not checked.

| Short name | Document |
|---|---|
| writes doc | `docs/BOINK_WRITES.md` (W0 to W7, sections 3 to 10) |
| signals doc | `docs/BOINK_SIGNALS.md` (4.6 update rule, 8.1 limits E1 to E11) |
| boink doc | `docs/TEMPLATES_DESIGN.md` (5.11 sets, 5.12 derived index lists) |
| flavors doc | `docs/BUILD_FLAVORS.md` (axes, steps S1 to S8) |
| animation doc | `docs/ANIMATION_DESIGN.md` (steps A4 to A10) |
| review | `.tmp/design/consolidate-review.md` (F1 to F22) |

## 1. The decisions (user, 2026-11-24)

| Point | Decision |
|---|---|
| Reactivity model | Precompiled hole tracking stays (`hostlib/engine/README.md` "Three stages"). No signals |
| The model of change | Lens scope (types), labels (read and write sets) and the cell compare. Remove the older narrowing methods that labels make unnecessary, and remove deprecated features. No deprecation period: there are no outside users |
| `Html` gates | `each_eq`, `focus_eq`, `memo`, `each_policy` leave `Html`, also where C0 found a win on wide writes. The workaround for a reply or task write that writes all is in 3.1 |
| Quiet | DVUI gets labels (sets in the DVUI host, `scope` and `.writes` in `Dvui`, labels in the DVUI apps). Then `.quiet()`, `Attr.quiet` and the quiet bit outside `on_select` go. This is the user's explicit exception to the DVUI freeze, for this work only |
| The gate engine | Stays only while DVUI needs it. Measured again after DVUI has labels (C4d) |
| `computed` | Must not need a field that the user declares in `Model`. A design step (K0) compares boink-owned places with measured cost and records the decision before K1 |
| `effect` | `writes=` on `<boink:effect>` is allowed: a promise that the check host checks. It is the first promise in templates |
| Many places | The user wants precision with many places. H stays in the plan, after X, with a synthetic 1,000-place app as its gate. The read mask stays a `u64` |
| H size budget | 800 B per app |
| Who builds | The desktop session builds every C, K, X and H step, also in the boink session's files, one step at a time with the boink session's agreement (6.1, "Files held") |

## 2. What the code says

| Item | Fact |
|---|---|
| Quiet | With sets the engine keeps the quiet bit only for `on_select` (code 23, the select refresh) [source: `hostlib/engine/compile.zig:89`, `:1164` `setsMode`]. Left: `Attr.quiet` [source: `packages/core/Attr.roc:42-47`], `Prop.quiet` [source: `packages/dvui/Prop.roc:60-61`] and 5 DVUI files that call `.quiet()`: `examples/dvui/todos.roc`, `examples/dvui/tailwind/todos.roc`, `tests/dvui/apps/todos_css.roc`, `tests/unit/dvui/Todos.roc`, `tests/dvui/typing/ok_helpers.roc`. It saves 0 calls in DVUI todos [measured: 9.3] |
| Template view flavor | Gone since W7: a template app builds on its op list, which always has sets (writes doc 7, W7 result (2)) |
| `each_with` fingerprint | `EachBy` kind 1 with `Str.inspect` [source: `packages/core/Lift.roc:210-211`; `zig/boink/src/gen.zig:2445-2461`]. The engine calls it only when the each's watched set resolves to all [source: `hostlib/engine/engine.zig:963`]. No example slot resolves to all [measured: 9.2]. Users that depend on it: `tests/unit/SharedTests.roc:40-48` (unlabelled; its expect counts the fingerprint call) and a boink component's outer-field `{#each}`, whose set is all [source: `zig/boink/src/gen.zig:2459`] |
| Gates | DVUI gates every `Dvui.each`, `Dvui.focus`, `Dvui.each_with` [source: `packages/dvui/Dvui.roc:1332`, `:1357`, `:1413`] and has no sets [source: `platforms/dvui/host/engine/engine.zig:111-119`]. Outside DVUI, gates win only on wide writes and cost size and allocations [measured: 9.1] |
| The path cap | `PATH` keeps 63 paths, read and write together [source: `compile.zig:459-461`, `:477-494`]. A read path past the read bits gets bit 63, and `maskOf` sets bit 63 for every write that is not empty [source: `compile.zig:504-507`]: a hole that reads a late path wakes on every write. A write of a path past `PATH` is all [source: `compile.zig:487`, `:505`]. boink keeps 64 paths per `.boink` file, then the root field's bit, or all [source: `zig/boink/src/gen.zig:1372-1382`]. No example is near the cap: largest app 11 read paths, largest template and region 7 [measured: 9.4] |
| Label scopes are not templates | A label scope and a component's place scope compile inline into their parent template [source: `compile.zig:869-870`]; only each, show, switch and keyed make slots, so templates [source: `compile.zig:975-980`] |
| `task_of` | A `Switch` of kind 0 [source: `packages/core/View.roc:92-93`]: one branch template for each new key (E8, signals doc 8.1). The task node's act already gets the model [source: `View.roc:245-258`]. boink's keyed task keeps "all" [source: `docs/TEMPLATES_DESIGN.md:455`]. Users: `View.load`, `Dvui.task_of` [source: `packages/dvui/Dvui.roc:1446-1447`], and the 6 desktop sched apps `tests/desktop/sched/apps/{mirrors,notes,dashboard,lists,checks,search}.roc`. No web example or e2e test uses it |
| `focus_keyed` path | Dead: no producer since W6 [source: `View.roc:42-45`; producers only `Lift.scope` and `Lift.stored`, with byte 1, `Lift.roc:45`, `:543`]. 0 slots in every example [measured: 9.5]. Left: the slot kind, the skip rule, the origin step [source: `engine.zig:741`, `:848-858`, `:1750`], `compile_html_test.zig:150`, and `Template.roc:122`, which lowers every `Keyed` to op 7 `n` 0 |

## 3. Mechanisms: keep or remove

| Mechanism | Verdict | Reason | Users | What removal needs |
|---|---|---|---|---|
| `focus_keyed` engine path | Remove (C1) | Dead | `compile_html_test.zig:150`; `Template.roc:246` | An op 7 `n` 0 without the label mark becomes a plain scope (its child; sets of the scope around), never wrong; a test asserts it (F17). `View.Keyed` stays as the carrier of label scopes and stored marks |
| `each_with` fingerprint | Remove (C2) | Labels replaced it. An `each_with` whose set is all then refreshes every item after any write that reaches it, an item write too (the origin rule must not narrow it): wider, never wrong | `tests/unit/SharedTests.roc:40-72`; boink components with an outer-field `{#each}` | `Lift.each_with`, boink, `watchChanged`, `TestHost` `HasDeps`; -3.5 to -5.2 KB per app with an `each_with` [measured: 9.2] |
| `Html.each_eq`, `focus_eq`, `memo`, `each_policy`; the web G axis; the desktop gates default | Remove (C3) | User decision 2. `memo` is `focus_eq` [source: `Lift.roc:104-108`], so it goes with it (F13) | `examples/gates.roc`, `tests/e2e/gates_test.roc`; `examples/edits.roc:93` and the `each_eq` steps of `tests/e2e/edits_test.roc:56-60`; `tests/unit/TestHostTests.roc:159-232`, `:294` | The `Lift` forms stay for DVUI; the tests move to `Lift` or go. G rows of `zig/boink/src/flavor.zig`, the two `-gates` bundles of `scripts/release.sh`; `BOINK_ENGINE_GATES` default 0 (`platforms/desktop/host/build.rs:52`): -4,979 B of engine text [measured: 9.1.1] |
| Quiet (`Attr.quiet`, `Prop.quiet`, the bit outside `on_select`) | Remove (C4) after DVUI has labels | User decision 1 | DVUI: 5 files | C4a to C4c (6.2) |
| The gate engine, `Lift` gated forms | Keep while DVUI needs them; decide in C4d | DVUI's lists and parts are gated | DVUI | C4d measures DVUI with labels, gates on and off |
| `keeps_items` / shape mode | Keep | It says "kept items did not change" after a list change. A label cannot say that | TodoMVC, jsbench, tasks, blocks | - |
| `up` mode (`on_list`, `on_select`) | Keep | It states the origin. `on_select` keeps its bit as the select mode | each item handlers | - |
| `focus_policy` | Keep | A policy (an invariant), not a narrowing form | DVUI pages example | - |
| Unlabelled hand-written L3 ("all") | Keep | The safe fallback | Every L3 part outside a scope | - |
| `release-nosets` host (N axis) | Keep while DVUI has no sets; review after C4b | The only web build of the engine's no-sets path; baseline of `scripts/boink-ops-diff.sh` | 2 scripts | - |
| DVUI-only `Lift` forms (`focus_with`, `focus_shared`, `each_shared_eq`, `each_eq_computed`, `each_with_eq`) | Keep while DVUI uses them; review after C4d | - | DVUI | - |
| DVUI deprecated forms (typed `Style` fields, `Dvui.layout(Dvui)`) | Leave frozen | The user's exception covers labels and quiet only | DVUI apps | - |
| Generated lenses for L3 (writes doc 8) | Not now | Its trigger, "the check host finds wrong names in real use", has not fired [inferred: no such line in the CHANGELOG]; the role of L3 is open (writes doc 10); a generator must read the model type, which boink does not parse (P3) | - | Revisit after H |

### 3.1 The workaround for a write of all (after C3)

A root reply or task write in plain Roc is an opaque `s -> s`, so it writes all (writes doc 3.5). Without `each_eq`, it refreshes every list it reaches.

| Case | Workaround |
|---|---|
| A reply or task write that a handler starts | Put `.writes(labels)` on that handler, or put the handler in an `Html.scope`: its replies and task writes get its labels (W2) |
| A subscription's tasks and replies | Put the subscription in an `Html.scope` (W7) |
| A reply that changes one part | Start it from a handler under a `focus` of that part's lens: `Ctx.zoom` lifts the reply, and it gets the scope's labels |
| A reply that changes a list structure | `on_edit` reports from the handler, or `.keeps_items()` |

## 4. `computed` and `effect`

Both keep the rules of the writes doc 10, last paragraph: one model, a handler is `s -> s`, no framework type in a user's signature, no free-standing cells.

### 4.1 `computed`: a cached derived place

| Question | Design |
|---|---|
| Where the value lives | Decided in K0 (4.1.1). It must not be a field that the user declares |
| Its label | The path of its place. Holes read it by place |
| Its read set | boink: the bindings of its expression (as a hole, boink doc 5.11). L3: the label scope around it, or all at the root: a promise, checked |
| Carrier | No new `View` variant (each variant costs code in each lift): `Sub("derive", reads, On("derive <writes>", 0, With(act)))`. The engine handles kind `derive` itself |
| When it runs | At mount, before the root holes. Then once at the start of each `refreshAll`, after all acts of the event, when its read mask meets the write's mask (all for replies, task writes, hosts without sets) |
| What a handler sees | A derived value as of the last refresh. A handler with several acts, or a reply, does not see a value that its own write would change (F16) |
| Glitch freedom | All derives run before any hole, in source order. A derive that reads a later derive's place is a load error (L3) or sorted by boink |
| Equality cut-off | The act compares the new value with the stored one (`==`) and writes only a change; then it reports `Ctx.say!` kind 11. No report: its place is not added to the write. With today's path bits the addition is one `\|` (F14) |
| Pure | The L3 wrapper gives the user's function `s -> k` only, no `Ctx`: a derive cannot start tasks |
| Scope | Root level in K1 to K3. A derive in an item is K5, later |
| Check host | After each refresh, run every derive again and compare: a changed value is a "derived" line. A handler that writes a derived place is a "derived written" line |
| Static render, `TestHost` | Apply the derives before they read the model (render law); `Ctx.none` takes the report |
| Cost | One Roc call per derive whose inputs changed, not one per reading hole. E4 stays: the recompute is from nothing |
| Derived index lists (boink doc 5.12) | Stay for a writable filtered `{#each}`: its items are source items |
| Against `{@const x = e}` | `{@const}` is inlined into each hole that uses it, so each reader pays E4, and it has no place, so it cannot be read by label or cut off (F21). `{@derived}` is computed once per write that meets its read set, and its readers wake only when its value changed |

#### 4.1.1 The place (K0 decides; costs to measure)

| Option | How | Fit with the rules | Cost to measure in K0 | First assessment |
|---|---|---|---|---|
| O1. An optional field that boink adds to the `Model` alias it emits | `{@derived left : U64 = e}`; boink writes `left ?: U64` into the record type of the template's `Model`. The user's `init!` omits it; the derive writes it; readers use `m.?left`, which is always `Ok` after mount | One model; the user declares nothing | Bytes per app (the `.?` match per reader, the optional byte and padding); the keep codec (D4) with an optional field | Type-checks and runs on the current nightly: an `init` without the field, a derive that adds it [measured: `.tmp/consolidate/opt.roc`, `tools/roc/roc`, "before 99 after 2"]. Templates only. boink needs the type, so `{@derived}` needs an annotation (boink does not infer types, P3) |
| O2. A generated wrapper model | boink makes the app's model `{ user : Model, derived : {...} }` and lifts every handler with one lens | The wrapper type shows in `app.roc` (`main`, `init!`): a framework type near the user's signatures | Bytes per app (one more lens in every lift) | Templates only; larger [inferred] |
| O3. A cache owned by the derive's block | The engine keeps the value with the block and passes it to the holes under the derive | No model field | Needs a channel for a value whose type the platform does not know | Roc has no erased value at the platform boundary; the callables are typed by the app's `Model` only. A channel needs a `Str` encoding of the value (E6) or new glue per type [inferred]. K0 records it as not possible, or measures a `Str` form |
| O4. A host slot of a boxed value | As O3, with a `Box` in `Template.Call` | No model field | As O3, and a call layout change in every host (web, desktop, DVUI), boink doc 5.12 | As O3 |
| L3 (any option) | L3 has no generator, so its place is a lens that the user gives. With O1 the user can make it an optional field, so `init!` needs no value | The user states a place, not a value | - | Accepted residual for L3; K0 records it |

Recommendation for K0 to confirm: O1 for templates, the lens form for L3. K0 decided (section 10): O1 for templates; for L3 a user-declared optional field with a get and put form in place of the lens.

L3 API (stand-in types checked with `roc check`, `.tmp/consolidate/sketch.roc`):

```roc
## `label` is the place it writes, from the root. Its read set is the scope around it.
computed : Str, Lens(s, k), (s -> k) -> View(s) where [k.is_eq : k, k -> Bool]
computed = |label, lens, f| Sub("derive", "", On("derive /${label}", 0, With(|s, _, _, _, ctx| {
	v = f(s)
	if v == lens.read(s) {
		s
	} else {
		ctx.changed!(label)
		lens.modify(s, |_| v)
	}
})))
```

boink syntax, at the root of an app template (Svelte 5 `let left = $derived(...)` as the reference): `{@derived left : U64 = todos.keep_if(|t| !t.done).len()}`. Errors: DERIVED (a name that is a field of `Model` already, or no type), DERIVED WRITTEN (a handler statement writes it), DERIVED CYCLE.

### 4.2 `effect`: a keyed node that runs a task

| Question | Design |
|---|---|
| What it is | `task_of` with one template for all keys, a read set for its key, a write set, and a name |
| Node | `effect = \|key, task!\| Switch(1, View.str_fn(key), \|_\| Sub("task", " ", On("task", 0, With(\|s, _, _, _, ctx\| { k = key(s); ctx.run!(\|io\| task!(k, io)); s }))))`. Kind 1 remounts one template. The act reads the key from the model at mount, so no engine or host change is needed (F7); the hosts read the argument as before |
| Key change | The old node's block is freed, which cancels its task (the task sees `Err(Canceled)`); the new node mounts and starts. As today |
| Lifetime | The block where it is placed: the root, a `show` part, an item |
| Read set | The read set of its key hole (the switch slot's `deps`, skipped when the write misses it [source: `engine.zig:810`]). boink: the key's bindings, not "all" |
| Write set | L3: the label scope around it (W7). boink: all, or `writes="..."` on the element: a promise, checked by the check host (the read set check after a task write). It is the first promise in templates; `boink explain` marks it |
| L3 API | `Html.effect : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)`. `Html.task_of` goes (no alias); `View.task_of` becomes `View.effect` under its old name too, because frozen DVUI calls it (`Dvui.roc:1447`), with no DVUI change; `View.load` is built on `effect`; unkeyed `task` stays |
| boink syntax | `<boink:effect key={query} writes="results" on={\|_\| ctx.run!(\|io\| search!(query, io))} />` replaces `<boink:task key=...>` |

## 5. Scale: many places in a `u64` mask

### 5.1 Two candidates

Both stay never wrong: a false wake is an extra call.

| | H-lite: uncapped tables, nearest kept prefix (F3) | Region bits: (template, innermost label scope) |
|---|---|---|
| Write paths | An uncapped table. A write set is a `u32` set id, carried in today's `u64` (no ABI change in the desktop C ABI, `platforms/desktop/engine/engine.zig:537`, F5) | The same |
| Read paths | The first 63 get bits. The root fields are kept first (they are few). A later read path gets the bit of its nearest kept prefix (`c7.f3` gets `c7`). With no kept prefix: bit 63, which a write sets only when it overlaps such a path (the overflow paths are kept in an uncapped list) | Bits local to a region. Holes and slots keep a region id and a local `u64`. `maskFor(region)` is made once per refresh, at the first visit |
| Engine state | None new | Per region: up to 63 path ids (252 B), a cached mask and an epoch for `DEPS`, `KDEPS`, `EDITS` (3 x 8 B + 4 B). `EDITS` needs a suspension depth, since `reconcile` sets it to 0 for inner eaches (F4, `engine.zig:991-993`) |
| Work per write | As today | Per region visited: its read paths x \|w\| compares |
| Wasm | About 10 lines of logic, +150 to +300 B [inferred] | +400 to +900 B [inferred] |
| Late `switch`, `devSwap` | Exact for new paths that have a kept prefix | A new branch is a new region; `devSwap` makes new regions |

False wakes on paper [inferred], extra hole calls per write, for a write of one field. Shapes: "wide" is R root fields of F = 20 fields each, every hole reads one field under a scope of its root; "deep" is 10 roots of N/10 fields.

| Paths | Today | H-lite, wide | H-lite, deep | Region bits, wide or deep |
|---|---|---|---|---|
| 64 | about 0 | 0 | 0 | 0 |
| 256 (wide: 13 x 20) | about 75 % of holes wake on every write | 19 (the siblings under the same root) | 24 | 0 |
| 1,000 (wide: 50 x 20) | 94 % | 19 | 99 | 0 |
| 10,000 (wide: 500 x 20) | 99 % | 437 roots have no bit: about 87 % of holes wake | 999 | 0, while each region has 63 read paths or fewer |

Region bits are exact in every column; H-lite is exact only up to the root's width and fails when the roots pass 63. boink folds before the engine sees anything (64 paths per file, F2), so a large template needs its own step (H2) for either candidate.

### 5.2 Recommendation

H-lite first (H1): it is cheap, it removes the worst failure (a late read path wakes on every write; a late write is all), and it changes no ABI. Then the synthetic app decides region bits (H3): build them when H-lite leaves more than 5 % extra hole calls on the synthetic app's script of 100 writes (wide 1,000, deep 1,000, wide 10,000). On paper that is the deep and the 10,000 shapes, so region bits will most likely be built [inferred]; the measurement decides.

## 6. Step plan

### 6.1 Order and the files held

Accepted order (the boink session, revision 2). The C, K, X and H steps are built by the desktop session, one at a time, each with the boink session's agreement when it touches the boink session's files.

| Order | Steps | Who | Why here |
|---|---|---|---|
| 1 | S2 to S5 | boink | S2 to S4 done (`c79d3a5`); S5 in flight |
| 2 | C0 | manager | Done (`739a1e4`, section 9) |
| 3 | C1, C2 | desktop | No file of S5. Before A4, so the engine is smaller when A4 starts |
| 4 | C3 | desktop | After S5 commits (it holds `flavor.zig`, `build.zig`) and S6 (done, `0b2fc36`). Before M0/M1 (both change the `Html.roc` export list) |
| 5 | C4a to C4c | desktop | DVUI files first (C4a, C4b); C4c changes core and the engine, so it lands before A4, or waits until after A10 |
| 6 | `boink dev --host=desktop`, M0/M1 | boink | As planned |
| 7 | A4 to A10 | boink | Leaving blocks, revival, FLIP, the frame subscription |
| 8 | K0, K0b, K1 to K4 | desktop | On today's path bits (F14). K0b (design, no held file) may run early; K1 starts only after K0b's decision |
| 9 | X0 to X3 | desktop | After K1 and A9 (both change subscription handling) |
| 9b | V0 to V4 | desktop (V0, V1, V3), boink (V2) | After X2b (same `compile.zig` token loop); before H1, which turns the arm join into `joinSets` with a memo. V0 may run early (no held file). V1 done; V2 done 2026-11-27 (boink 0.17.0, BOINK_RUN_WRITES 15); V3 done 2026-11-27 (BOINK_RUN_WRITES 16); V3d, V3c and V4 done 2026-11-27 (BOINK_RUN_WRITES 16.6, 17): V0 to V4 complete |
| 10 | H0 to H3 | desktop | Last: the risky one. H1 (H-lite), C0 (d) again with the synthetic app, then H3 only by its rule (5.2) |
| 11 | TB0 to TB6 | desktop (TB0 to TB4, TB6), boink (TB5) | TB0 any time (no held file). TB1 needs K2; TB2 changes `engine.zig` and `compile.zig`, so it comes after H3; TB5 after K3 and L1. Earlier only if an app needs a list over 100k rows (writes doc 8) |
| any (BM0, BM1 early) | BM0 to BM6 | desktop | No held file. BM0 and BM1 before K1, so the "sizes" gates of K1, H1 and later steps use the record. BM3 to BM4 any time after BM2 |
| any, then 9c | SP0 to SP6, FZ1 to FZ3 | desktop | (docs/BOINK_SPECS.md, 1abbccd) SP0, SP1 and FZ1 any time (new files; A4 to A10 are done). SP2 after M1. SP3 to SP6 (9c) after the task work (AW1 to AW4) and before V0 to V4 and H3, so V and H3 gate on specs. FZ2 with H3.1. FZ3 after SP3. Nothing goes upstream to `roc-playwright` without the user's approval (06, SPECS Q3): keep the stopgap `evaluate!` file; tell 06 when the list of missing steps is final |
| any | C4d, C5 | desktop, manager | C4d after C4b; C5 with each step's docs, then a sweep |
| any | DP0 to DP5 | manager (dispatched) | (deployment recipes, 2026-11-28; design `.tmp/design/ssr.md` with its review `ssr-review.md` and the decisions at its end) DP1 any time (new files only). DP0 any time (SP3e done, e85f18f). DP2, DP3 after DP0 and DP1. DP5 after DP2. DP4 last (it writes the DP5 result into RECIPES). `ci.sh` lines of DP2 merge with SP6 and DL1 |

Files held (do not edit while held):

| Holder | Files | Until |
|---|---|---|
| S5 (boink) | `zig/boink/src/main.zig`, `dev.zig`, `keep.zig`, `flavor.zig`, `build.zig` (web flavor functions), `tests/boink/dev_keep/run.sh` | S5 commit |
| M0/M1 (boink) | `packages/html/Html.roc`, `platforms/web/www/runtime.js` | M1 commit |
| A4 to A10 (boink) | `hostlib/engine/*`, `packages/core/*`, `zig/boink/src/gen.zig`, `parse.zig`, `platforms/web/host/*` | Each A step's commit; the whole range from A4 to A10 for the engine |

### 6.2 Steps

Gate words: "sizes" is `scripts/perf-record.sh sizes` (the `ci.sh` step `sizes`, since BM1): the release wasm of counter, jsbench, TodoMVC, stress, shared, `outer_tpl`, widgets, jsbench_tpl and todomvc_tpl (`--opt=size`), jsbench_tpl (`--opt=speed`) and runtime.js, against `perf/sizes.tsv`. A size over its budget fails; a size that differs from the record passes and asks for `scripts/perf-record.sh sizes --update`. A step with a budget in its row runs `--update` in its commit and sets the budget of each changed line to the recorded size of the commit before plus the row's budget; "calls" is `scripts/boink-ops-diff.sh`, `scripts/l3-sets.sh` and the hole counts in the e2e tests; "allocs" is `tests/e2e/alloc_limits.txt`; "web" is e2e-web-1 and e2e-web-2 (a new test gets a line in `tests/e2e/parts.txt`); "desktop" is the desktop host build, `scripts/desktop.sh test` (the `ci.sh` steps desktop-host, desktop-test-1, desktop-test-2 and desktop-test-3, since CI1 and CI2), `tests/desktop/alloc_limits.txt` and `SCHED_CALLS` (`scripts/desktop.sh:303`); "DVUI" is `dvui-check`, `dvui-test-engine`, `dvui-test` and the `expect calls` lines of `tests/dvui/scripts/*.txt`; "goldens" is `zig build boink-test` (HTML goldens included). [E] marks a step in `hostlib/engine` (shared with the desktop and DVUI hosts); [C] one in `packages/core`. Owner of every step: the desktop session.

| Step | Work | Files | Gate (budget) | Depends on |
|---|---|---|---|---|
| C0 | Measure gates, the fingerprint, quiet in DVUI, read paths, `SLOT_KEYED` | `.tmp/c0/` | Done (section 9) | - |
| C1 [E][C] | Remove the `focus_keyed` engine path; an unmarked op 7 `n` 0 is a plain scope | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig`, `packages/core/Template.roc`, `View.roc` (doc), `TestHost.roc` | New unit test: an unmarked op 7 `n` 0 makes no slot and its holes refresh; `zig build test`; calls and allocs equal; sizes equal or smaller; web; desktop; DVUI. **Done** (2026-11-25, 9.8) | C0 |
| C2 [E][C] | Remove the fingerprint; an `each_with` whose set is all refreshes every item after any write that reaches it, item writes too | `packages/core/Lift.roc`, `View.roc`, `TestHost.roc`, `tests/unit/SharedTests.roc`, `zig/boink/src/gen.zig`, `hostlib/engine/engine.zig`, goldens | New test: an unlabelled `each_with`, a row write of the shared state shows in every row (fails with no fingerprint and the old origin rule); `SharedTests` expects updated; `SHARED_BUY_CALLS`, `OUTER_MARK_CALLS` unchanged; calls; allocs; sizes: shared, `outer_tpl`, widgets smaller by 3 KB or more, the rest equal or smaller (F19); goldens (boink version up); web; desktop; DVUI. **Done** (2026-11-25, 9.9) | C0 |
| C3 | Remove `each_eq`, `focus_eq`, `memo`, `each_policy` from `Html`; the web G axis and its 2 bundles; desktop `gates=false` by default; `examples/gates.roc` and `gates_test` go (DVUI keeps `tests/dvui/apps/gates.roc`); `edits.roc` loses its `each_eq` list; the `TestHostTests` gate expects move to `Lift` forms; the 3.1 workaround in the `Html` docs | `packages/html/Html.roc`, `zig/boink/src/flavor.zig`, `build.zig`, `scripts/release.sh`, `examples/`, `tests/e2e/`, `tests/unit/TestHostTests.roc`, `tests/e2e/parts.txt`; `platforms/desktop/host/build.rs`, `scripts/desktop.sh` | Shorter export list; default release sizes equal; `tests/boink/flavor/` golden; web (`scripts/e2e-web-parts.sh check`); desktop (engine text about -4,979 B, `SCHED_CALLS` equal); DVUI. **Done** (2026-11-24, 9.7) | C0, S5, S6 |
| C4a | DVUI baseline: hole calls of every DVUI script and app, recorded | `.tmp/c4/` | A table in this doc. **Done** (2026-11-25, 9.10) | C0 |
| C4b | DVUI labels: `sets` in the DVUI host, `Dvui.scope` and `.writes` (`Prop.writes`), labels in the DVUI apps | `platforms/dvui/host/engine/engine.zig`, `packages/dvui/Dvui.roc`, `Prop.roc`, `examples/dvui/`, `tests/dvui/` | DVUI; hole calls per script equal or lower than C4a; DVUI host size growth stated; nothing outside DVUI changes. **Done** (2026-11-25, 9.11) | C4a |
| C4c [E][C] | Remove `.quiet()`, `Prop.quiet`, `Attr.quiet`, the quiet bit outside `on_select` (the select mode), `hint_quiet` | `packages/dvui/Prop.roc`, the 5 DVUI files, `packages/core/Attr.roc`, `Template.roc`, `TestHost.roc`, `hostlib/engine/compile.zig`, `engine.zig`; desktop and DVUI adapters (hint strings) | DVUI hole calls as after C4b; web and desktop sizes equal or smaller; calls equal; web; desktop. **Done** (2026-11-25, worktree at `cf2805b`, `.tmp/c4c/`): `Attr.quiet`, `Prop.quiet`, the 5 `.quiet()` calls (`ok_helpers.roc` takes `.writes("draft")`) and `hint_quiet` (the web host's dead `hint_quiet` line stays: peer file) are gone; `compile.zig` `selectMode` clears bit 2 without bit 1 on every host (was `setsMode`, sets only); the engine's `Write.quiet` and `Why.quiet` are `select`. DVUI calls equal to base on every engine (12), walk (90), sched and runner run; DVUI release host 3,555,852 -> 3,555,748 B. Web: 41 release wasm files (40 apps and the release host) -7 B each, 38 identical, none larger. Desktop engine lib (sets on) text 298,249 -> 298,169 B; the test-only no-sets lib +33 B (bit 2 is now cleared there too) | C4b; before A4 or after A10 |
| C4d | Measure DVUI with labels, gates on and off; decide the gate engine (if DVUI no longer needs it: a step to remove it, the `Lift` gated forms and the nosets host) | `.tmp/c4/` | A table and a decision in this doc. **Done** (2026-11-25, 9.12: keep the gates; DVUI's unlabelled apps need them; measure again after their labels and X1) | C4b |
| C4e | Labels in the 8 unlabelled DVUI apps (widgets3, css, extras, rules, uploads, checks, ticker, scopes) and in cull, flexgrid, lists (`.keeps_items()` as in the 9.12 probe); the desktop sched `search` app gets labels and the desktop script driver gets `expect calls` (6cc68e4 note: desktop search still makes 5 calls per input, DVUI 2) | `examples/dvui/`, `tests/dvui/`, `tests/desktop/sched/`, `platforms/desktop/host/src/script.rs` | DVUI and desktop hole calls equal or lower; render law; 0 live allocations. **Done** (2026-11-25, 9.14: every script equal or lower; the desktop `expect calls` counts the whole step) | C4b, X1 |
| C4f | Run C4d again; if DVUI no longer needs the gates, remove the gate engine and the `Lift` gated forms (9.12 lists the scope) | as 9.12 | as C4d, then the removal gates | C4e; after A10 |
| C4g | The desktop `expect calls` counts the whole step (`engine::stats()` is a running total); DVUI counts the last refresh. Give the desktop the calls of the last refresh (`platforms/desktop/engine/engine.zig` `refreshed`, `host/src/engine.rs`), then make line 41 of `tests/desktop/sched/search.txt` `expect calls 2` as in DVUI (9.14) | `platforms/desktop/engine/engine.zig`, `host/src/engine.rs`, `script.rs`, `tests/desktop/sched/search.txt` | desktop sched; mutant. **Done** (2026-11-25: `boink_engine_stats` slot 14 `LAST_CALLS`, the calls of the last mount or refresh, as DVUI's `STAT_CALLS`; `expect calls` reads it; desktop build, `scripts/desktop.sh sched` and desktop-test pass; mutants killed at lines 36 and 41) | C4e |
| C4h | A task node that starts at init (the `watch` task, `when!`) keeps writes "all", so the rules relay, spawn, flag, busy and compute clicks end with 7 calls (9.14 finding). The DVUI adapter gives such a task the label scope it starts in | `tests/dvui/apps/rules.roc`, `tests/dvui/sched/rules.expected` (was: `platforms/dvui/host/engine/engine.zig`, `tasks.zig`) | rules sched golden lower; DVUI gates. **Done** (2026-11-27, no host change): the 9.14 cause was wrong. The `watch` task node already writes its own scope at init on every host: the starter of a task node mounted at init runs through `fire`, so its tasks keep `Sub.deps` (DVUI `startMounted`, web `fire` from JS, desktop `boink_engine_act_writes`); dropping its `Dvui.scope("presses reached", ...)` turns press 3 from 1 call into 7. The 7 calls came from the task writes of handlers at the root: a handler's tasks keep `Handler.reply` (the label scope around it, or its writer list), not its own `.writes` (WRITES 3.5), so with no scope they wrote all. The restart, relay, spawn, flag, busy and compute buttons are now in a `Dvui.scope` of what they and their tasks write (no `.writes`). Golden: relay 7 to 1, spawn 7 to 1, flag 7 to 1, busy 7 to 2 (twice), compute 7 to 1 (script sum 169 to 133); the task trace equal. Mutant: the flag scope dropped fails the golden (flag 7) | C4e; with X1 |
| C5 | Docs: signals doc 4.6, 4.7 rows; `hostlib/engine/README.md`; writes doc 3.6, 5; `docs/TEMPLATE_TARGETS.md:22`, `:81` (gates are DVUI only, F22); CHANGELOG | docs | Links and line numbers checked against the tree. **Partly done** (2026-11-25): writes doc 3.6, 5, 6 and the `Prop.quiet` row; `docs/BOINK_SHARED_STATE.md` (a changes table; C2 rules); `docs/TEMPLATES_DESIGN.md` (fingerprint rows); `docs/BUILD_FLAVORS.md` (G axis gone); `docs/dvui/CONCEPTS.md`, `TROUBLESHOOTING.md` (`.quiet()` changes nothing since C4b); `docs/gpu/blitz-design.md`, `DESIGN.md`, `PERF-PASS.md`, `followups.md`; comments in `packages/dvui/Prop.roc`, `platforms/dvui/host/engine/engine.zig`, `tests/e2e/outer_test.roc`, `shared_test.roc`, `tests/desktop/sets/labels.roc`, `examples/outer_tpl/app.roc`, `examples/shared/app.roc`, `scripts/boink-e2e.sh`. C5 rest (after A10; held or dirty files, line numbers of 2026-11-25): (1) `hostlib/engine/README.md:7`: old `1,925`; new `2,114` (the line count of `engine.zig`); (2) `hostlib/engine/README.md:36`: old ``Gate (`each_eq`, `focus_eq`)`` ... ``engine.zig` 862``; new ``Gate (`Lift.each_eq`, `focus_eq`; DVUI only since C3)`` ... ``engine.zig` 1028``; (3) `hostlib/engine/README.md:73`: old the row ``Sibling `focus_keyed` scope with another key \| No (a promise, checked in debug)``; new: delete the row (C1); (4) `hostlib/engine/README.md:78`: old ``(`engine.zig:636`)``; new ``(`engine.zig:1094`, `DEPS`)``; (5) `hostlib/engine/README.md:98`: old ``a watched hole (`each_sel` key, `each_shared` fingerprint)``; new ``a watched hole (the `each_sel` key; the `each_with` fingerprint went in C2)``; (6) `hostlib/engine/README.md:156`: old ``(keys, hints, `focus_keyed`, gates) \| `engine.zig:1641` (`verify`)``; new ``(keys, hints, gates) \| `engine.zig:1809` (`verify`)``; (7) `hostlib/engine/compile.zig:88-89`: old ``DVUI's `Prop.quiet` sets it on the DVUI host, which has no sets.``; new ``DVUI's `Prop.quiet` sets it, but the DVUI host has sets since C4b, so it is cleared there too (C4c removes it).``; (8) `hostlib/engine/compile.zig:1209-1210`: old ``A host without sets (the DVUI host, `Prop.quiet`) keeps the bit.``; new ``A host without sets (`nosets-release`, test only) keeps the bit.``; (9) `packages/core/Attr.roc:42`: old ``# DVUI only (`Prop.quiet`, frozen; docs/BOINK_WRITES.md 3.7)``; new ``# DVUI only (`Prop.quiet`, frozen; docs/BOINK_WRITES.md 3.7; it changes nothing since the DVUI host has sets, C4b; C4c removes it)``; (10) `platforms/desktop/engine/engine.zig:175` (dirty, A5 desktop): old ``The gates (`each_eq`, `focus_eq`, `memo`, the `each_with` fingerprint): off by``; new ``The gates (`Lift.each_eq`, `focus_eq`, `memo`; the `each_with` fingerprint went in C2): off by``; (11) `docs/BOINK_SIGNALS.md:145`: old the `focus_keyed` row of 4.4; new: delete it (W6; engine path C1); (12) `docs/BOINK_SIGNALS.md:195` (4.6): old ``Sibling `focus_keyed` scopes with another key \| No \| ...``; new: delete the row (C1); (13) `docs/BOINK_SIGNALS.md:200` (4.6): old ``All items of an `each_shared` when the fingerprint of the shared state changed, after any write \| Yes, fully \| ... The fingerprint hole is called one time for each refresh of the slot``; new ``All items of an `each_with` that a write reaches (by its pair scope labels, else every write), an item write too \| Yes, fully \| The items read the shared state (`docs/BOINK_SHARED_STATE.md`). No hole call (C2)``; (14) `docs/BOINK_SIGNALS.md:201` (4.6): old ``(`each_eq`, `Dvui.each`)`` and ``On the web only the gates flavor of the platform (`platforms/web/gates.roc`) has this engine; the default host compiles a gate as its child (an ungated scope, the same page)``; new ``(`Lift.each_eq`, `Dvui.each`)`` and ``Gates are DVUI only (C3): the web hosts and the default desktop engine compile a gate as its child (an ungated scope, the same page)``; (15) `docs/BOINK_SIGNALS.md:202` (4.6): old ``(`focus_eq`, `Dvui.focus`)``; new ``(`Lift.focus_eq`, `Dvui.focus`)``; (16) `docs/BOINK_SIGNALS.md:241` (4.7): old the row ``focus_keyed` keys show real disjointness``; new: delete it (C1); (17) `docs/BOINK_SIGNALS.md:251` (4.7): old the `focus_keyed` broken promise line; new: delete it (C1); (18) `docs/BOINK_SIGNALS.md:910` (8.1 E7): old ``The fingerprint of an `EachBy` ... is `Str.inspect` of those fields when it runs. Fixed for templates since M4``; new ``Gone (C2): an `each_with` has no fingerprint; a write that reaches its outer fields or shared state refreshes all items``; (19) `docs/TEMPLATE_TARGETS.md:22`: old ``(op list, blocks, keyed reconcile, gates, subscriptions, tasks)``; new ``(op list, blocks, keyed reconcile, subscriptions, tasks; gates in DVUI only, F22)``; (20) `docs/TEMPLATE_TARGETS.md:81`: old ``templates, cells, keyed LIS, sets, gates, tasks, the render law``; new ``templates, cells, keyed LIS, sets, tasks, the render law (gates are DVUI only, F22)``; (21) `CHANGELOG.md` (dirty): no C5 entry needed; docs only | C1 to C4. **Done** (2026-11-25): the C5 rest, with line numbers checked against the tree (README rows now `engine.zig` 2,147 lines, gate 1051, `runHole` 851, `verify` 1842; the signals doc rows were found at 145, 197, 202 to 204, 243, 253, 914); items 7 to 9 went with C4c (the comments and the `Attr.quiet` note are gone) |
| K0 | Decide the place (4.1.1): build O1 and O2 in TodoMVC template copies, measure size and calls; record why O3 and O4 are or are not possible; record the decision in this doc | `experiments/k0-place/` (no held file; may run early) | A table of measured bytes and calls; the decision. **Done** (2026-11-25, section 10; probes in `.tmp/k0/`) | C0 |
| K0b | Design (user, 2026-11-25): the engine and host interface that lets `computed` live with no root-level Model field, for templates and for L3. Options O3 (a cache owned by the derive's block; 10.1 `probes/o3.roc` type-checks), O4 (a host slot of a boxed or erased value) or another form: how the value crosses the platform boundary, the call layout change on web, desktop and DVUI, how holes under the derive read it. Measure against O1 (bytes per app, calls) as K0 did. For each option: does it keep the four Shpadoinkle rules (one model; a handler is `s -> s`; no framework type in a user's signature; no free-standing cells), with the reason. Recommend one for templates and one for L3; keep O1 only if every field-free option breaks a rule, and name the rule. Record in section 11 | `experiments/k0b/`, `.tmp/k0b/` (no held file; may run now) | Section 11 with the measured table, the rule check and the decision; result sent to the naming session for the user. Gates K1. Done (2026-11-25, section 11: O5, a table of closures over the value, for templates and L3; no Model field; O1 not kept) | K0 |
| K1 [E][C] | Engine and core: `Sub("derive", ...)` at the root, run at mount and before the pass, kind 11 cut-off, `\|` of its paths into the write, the order load error; check host lines; `View.render` and `TestHost` apply derives; the adapters pass kind 11 | `hostlib/engine/*.zig`, `packages/core/{Ctx,View,Template,TestHost}.roc`, `platforms/web/host/`; `platforms/desktop/engine/engine.zig`; DVUI host if it runs derives | New `tests/e2e/derived_test.roc`; a mutant with a too narrow read label fails on the check host; render law; sizes: at most +400 B per app with no derive; allocs; web; desktop; DVUI **Done** (2026-11-26, section 14: O5 per 11.8; +1,297 B per template app and +1,553 to +1,810 B per L3 app with no derive, over the +400 B row and the +1,100 B budget: 14.4 gives why) | K0 |
| K2 | L3 `Html.computed`; L3 TodoMVC uses it for `left` | `packages/html/Html.roc`, `examples/todomvc/` | TodoMVC calls equal or lower, its 15 tests; size of TodoMVC stated. User (2026-11-26): the derive engine code stays in every app; keeping it out of apps without `computed` is not worth the complexity, so size work is plain reductions only **Done** (2026-11-27; `View.computed` and `Html.computed`, the child form of 11.8 per L3; TodoMVC hole calls 159 -> 157 over the C0 steps, law ok 16). Size: +1,371 to +1,449 B per web app with no `computed`, all host engine code (in such an app the Roc side is unchanged), and TodoMVC +2,890 B against the +2,900 B gate (11.8). Before the size work the host part was +2,131 B of function bodies: `deriveChild` +1,027, `Compiler.node` +256, `readerFn` with `childFn` +214, `writeSet` outlined +164, `underScope`/`pathAt`/`nextPath`/`maskOf` about +170, `addEntry` out of `branchTemplate` +89 net; TodoMVC's own `computed` adds about +1,716 B of Roc. Cuts: one `nextTable` for both derive forms -216 B, `dropPart`/`mountPart` for show, switch and the child -103 B, bit masks for the shape and reader ops -21 B, one `compile.sameStr` -19 B (an inline `writeSet` was +40 B: not kept). User decision (2026-11-27): the K2 sizes are accepted; 9 `perf/sizes.tsv` budgets raised (record + 1 %, rounded up to 64 B, as for K1) | K1, M1 |
| K3 | boink `{@derived x : T = e}` with its errors (O1, or K0's choice); template TodoMVC uses it; `boink explain` | `zig/boink/src/{parse,gen,scope}.zig`, goldens; `zig/boink/src/lsp_analyze.zig` | Goldens (new `tests/boink/derived`, `err_derived_*`); boink-lsp-test (a new check fails without the change); calls; web | K2 |
| K4 | Later: a derive in an item | engine, core, boink | Its own probe | K3 |
| EW1 | (finding from the TB0 probe, 2026-11-26) `each_window` over a computed lens: 100,000 rows, a view of 50,000 sorted, on the release host costs about 220 ms per update, against under 1 ms for a stored list, with the same 51 hole calls and 16 keys. Reading (not measured): `Lift.each_window` reads the lens in every item hole (`packages/core/Lift.roc:280`, `:282`), so the filter and sort run 51 times. Confirm, then read the lens once per refresh (or per window) for every computed list. Probe in `.tmp/tables/` | `packages/core/Lift.roc` (and `View.roc` if needed) | The probe: about 1 ms per update; hole calls and keys equal; render law; sizes **Done, in part** (2026-11-26). Confirmed by timing against one read of the lens (a probe with one hole that filters and sorts: 2.8 ms): about 78 reads per update (2 in each of the 30 item holes, `get` and the `row_at` plan; 1 in each of the 15 place switches; 2 in the keys hole; 1 each in the top, bottom and filler holes). Now the rows keys hole plans the window once and gives each place an indexed key (`"\u(1)<index> <key>"`; a gap or a filler `win_spacer` + its rows, 2^31 up), so the env entry is the row's index in the list and no hole reads the plan; the item zoom is `each_computed`'s (`item_zoom`, shared with `each_of`): about 31 reads. Release host, the old and the new build run one after the other: 206 ms -> 88 ms per update (stored list 0.1 ms); check host 87 ms (TB0: 166 to 225), law ok 11; 51 hole calls and 16 keys in every step, as before. Not about 1 ms: no form in `Lift` can read the lens once per refresh, because a hole gets only the model and the env, so an item hole must read the list again; one read per update is also the floor of any read-once design (2.8 ms here). Once per refresh needs a value the host holds for the pass: the derive (K1's slot and table) with the list's keys and item holes as its readers (K2 child form, K3 list readers, K4 in an item), chosen over a separate per-refresh cache, which would be a second slot with the same lifetime and drop; under 1 ms needs TB (incremental). Other computed forms (`each_computed`, `each_eq_computed`, `each_policy`, `each_sel`, `each_with`) already read once per hole, the floor without the derive. Finding: `(a..<b).iter().map(f).collect()` in the keys hole crashed the check web host's renderer at mount (release ran; a Roc codegen fault, not minimized); `map_with_index` is used. Gates: `packages/core` tests, e2e-web-1, e2e-web-2, l3-sets, sizes (no size over budget), desktop-test-2 | K1 (Lift.roc is in K1) |
| EW2 | (EW1 result, 2026-11-26) `each_window` over a computed list reads the list once per pass: the keys hole and the item holes become readers of a derive (K1's host-held value for one pass), not of the lens. Needs the K2 child form, K3 list readers (a keys op as a reader) and K4 (an each_window inside an item). One filter and sort per update stays (about 2.8 ms in the probe), so under 1 ms needs TB's incremental table. Also: EW1 found a check-host renderer crash with `(a..<b).iter().map(f).collect()` capturing a list (release fine; `List.map_with_index` avoids it); reduce it to a Roc repro in docs/repro/ | `packages/core/Lift.roc`, engine reader kinds | The 100k probe at about one filter-and-sort per update (about 3 ms); calls and keys equal; render law; sizes | K2, K3, K4 |
| X-plan | (user, 2026-11-26) The task write-set design `docs/BOINK_TASK_WRITES.md` (e5731e1) replaces the hold. Order after K1: Y0 and AW0 (probes, no held file, may run early) -> H1 (the writer lists are lists of H1 set ids, BOINK_TASK_WRITES 5 row X2b; building them on u64 masks first would be done twice) -> X1 -> X2b -> X2 -> X3 -> C4h (DVUI half) -> AW1 to AW4 -> V0 to V4 -> H3. `writes=` is never built. Build with the doc's defaults for Q1 to Q7 | - | - | - |
| Y0 | Probe (BOINK_TASK_WRITES 5): the writer sketch built in release; size of one `Io(Model)` task against the writers form, `stat_allocs` per task start, `stat_alloc_bytes` of a group write, hole calls | `.tmp/y0/`, `experiments/` (no held file) | A table in BOINK_TASK_WRITES; the user may adjust the writer shape after it. **Done** (2026-11-26, BOINK_TASK_WRITES "Y0 result"; probe in `.tmp/y0/`): writers add 0 allocations per start; the search's writes make 8 hole calls (20 with one task set, 55 with `Io(Model)`); a group write of a list is in place (3.7 row 1 does not happen; the sketch's get-then-put `field` lens copies); size +1,580 B over the same task as `Io(Model)`, from the `Io(a)` instance per field type (a write-function writer: -50 B); the node's own start and end refreshes are half the calls (X2b: empty own set). Writer shape is a user choice (Y0.6 row 1) | K1 |
| Y0c | (user decision 2026-11-26: the opaque `Writer(a)` is taken) Find the cause of `Writer(a)`'s growth at `--opt=speed` (+1,753 B against one `Io(Model)` task; the `Io(a)` writers +912), with a `--debug` function diff, and remove it if it is in our code. Not a blocker for X1 or X2b | `.tmp/y0c/`, then `packages/core/` if a fix | The speed delta explained; fixed or recorded. **Done, recorded** (2026-11-27, BOINK_TASK_WRITES "Y0c result"): the Roc compiler's lambda-set specialization gives `writer_access`'s inner closure `\|s, _\| lens.modify(s, f)` two identical members per writer type (it captures the let-bound `tag`; the reply reaches the host boxed), so at speed each write body is in the reply dispatcher twice and `str_split` stays out of line: 1,431 of the 1,753 B; 322 B is the writer itself. Reproduced without core in `.tmp/y0c/repro/`. No code change: the one-line workaround (compute the tag in the call) saves 1,431 B at speed but costs 356 B at `--opt=size`, where LLVM keeps the duplicates out of line (+48 B). The `Io(a)` writers' +912 B has no duplicates: one `Io(a)` per field type (Y0) | X2b |
| Y0d | (Y0c side finding, 2026-11-27) Every web app, `sm` and the minimal repro included, has one more pair of identical lambda-set members in platform or core code (the Roc compiler duplicate of Y0c.3, `.tmp/y0c/repro/`). Attribute it with Y0c's tools (`.tmp/y0c/ir/dupsw.py`); if a one-line shape change in our code removes it without costing `--opt=size` bytes, take it. Nothing upstream without the user's approval. Low priority | `.tmp/y0d/`, then platform or core | Members attributed; fixed if free at size, else recorded. **Done, recorded** (2026-11-27, BOINK_TASK_WRITES "Y0d result"): the pair was a `dupsw.py` false positive (`Template.lower_attr`'s `Hole` and `On` arms call the same functions with different arguments); `.tmp/y0d/dupsw2.py` compares the case code. What every L3 app does have is `lower_node`'s or-pattern (`Template.roc` 174), one identical case per alternative, about 210 B of copies in `sm` at size; giving `Keyed` its own arm saves 88 to 147 B in apps without `each` but costs 27 B in `todomvc`, `stress` and `widgets` (the identical alternatives depend on the `View` layout), so no change. Real duplicate members (Y0c.3's kind) are in apps that run `lift` at run time: `todomvc` 11 pairs, `stress` 12, `jsbench` 2 (an `each` in a switch branch, a run-time `focus`, `each_sel`'s `put`); `sm`, `counter` and the template apps have none. Two shapes tried (B1, L1) leave them. New row Y0e | Y0c |
| Y0e | (Y0d finding, 2026-11-27) Apps that run `Lift.lift` at run time (an `each` in a `View.switch` branch, a run-time `focus`, `each_sel`) get two identical lambda-set members for every lifted closure (`lift_text`, `lift_keys`, `lift_diff`, `lift_fn`, `each_of`'s keys, the zoom's `over`/`take!`/`put`): `todomvc` 11 pairs, `stress` 12, `jsbench` 2 (BOINK_TASK_WRITES Y0d.3). Find a shape of `Lift`'s closures that avoids them (not B1 or L1 of Y0d), probe `.tmp/y0d/apps/e6.roc`; take it only if the sizes of `todomvc`, `stress` and `jsbench` at `--opt=size` go down and no budgeted app grows. Nothing upstream without the user's approval. Low priority | `.tmp/y0e/`, then `packages/core/Lift.roc` | Pairs gone at no size cost, or recorded. **Done** (2026-11-27, BOINK_TASK_WRITES "Y0e result"): the pairs are the compiler's call-pattern specialization (SpecConstr): it clones a closure whose captures are a value it knows (the zoom record), and the clone and the original are two members of one lambda set. The lifted closures of `lift_text`, `lift_keys`, `lift_diff`, `lift_fn` and `remove_if` now capture the zoom fields they call (read at lift time), not the zoom. Pairs: `todomvc` 11 to 7, `stress` 12 to 10, `jsbench` 2 to 0. `--opt=size`: `jsbench` -1,912 B, `todomvc` -1,798, `stress` -2,959, `widgets` -2,852, `shared` -196; the rest 0. Left: closures that capture the list `Lens` or pass the whole zoom on (`each_of`'s keys, the item zoom's `over`/`put`, the branch and derive closures); rebuilding the zoom in them saves nothing, capturing `lift_act_with`'s fields costs 1,656 B | Y0d |
| AW0 | Probe: the `Settle` carrier, the settle swap, the render law of a settled block (BOINK_TASK_WRITES 4, Q5) | `.tmp/aw0/` (no held file) | A probe app type-checks and runs; sizes recorded. **Done** (2026-11-26, BOINK_TASK_WRITES "AW0 result"): the carrier is `Template.awaits`, not a `Ctx.Send` case; an app with no await +21,675 B, an AW1 finding | K1 |
| AW0b | (AW0 findings, 2026-11-26; BOINK_TASK_WRITES "AW0 result") The `Settle` carrier of 4.3 cannot be built (`Ctx` cannot name `Template`/`View`; an import cycle crashes `roc check`; the boundary rule rejects unboxed `Await`/`View`); the working form is `Template.awaits` beside `gates`, op 17, `View.Await`, `roc_settle`. But it costs an app with no await +21,675 B (11,073 B the variant, lift arm, op 17 and field, about 40 times K1's `Derive` arm; 5,752 B the task's `Io({})`; 3,950 B child starts). Design subagent: find the cause with a `--debug` build (function by function), get the no-await cost near K1's arm, keep the render law (Q5 markers) and AW2's cancel gate (the only guard against a stale settle), and rewrite BOINK_TASK_WRITES 4.3 and the AW1 gate. If it cannot get near K1's cost, the await design goes back to the user (06) | docs/BOINK_TASK_WRITES.md, `.tmp/aw0b/` | A measured breakdown; a carrier with its no-await cost; AW1 gate set. **Done** (2026-11-26, BOINK_TASK_WRITES "AW0b result"; files in `.tmp/aw0b/`). The cause: a `View` inside a type the host sees (the settle box result in `Template`), about 10.7 KB, and task code in a box the host calls, 9.7 KB. The carrier is C5 (BOINK_TASK_WRITES 4.3): the start function is in `View.Await`, op 17 has an act box, there is one hosted `Host.settle!`, and the render hole (op 0) is only in the check flavor's `Law`. `Template` and `Ctx` do not change. No-await cost: +224 to +356 B in plain apps (K1: about 265); +1.4 to +3.9 KB in apps with many lifts (`todomvc` +2,233, `widgets` +3,893, over their budgets; K1: +0.9 to +2.2 KB). The 12-step swap test gives the same results (0, 10, 3, 0). The AW1 to AW4 gates are set in BOINK_TASK_WRITES 5. The rows AW1 and AW2 here still name the old `Ctx.Send` `Settle`; BOINK_TASK_WRITES 5 supersedes them. The user decides on the lift-app cost (06) | AW0 |
| AW0c | Probe (user decision 4 after AW0b, BOINK_TASK_WRITES "User decisions"): K1's `Derive` and C5's `Await` share one `View` variant, so every match on `View` pays one extra arm, not two. Measure todomvc, widgets, stress, counter, jsbench, shared, aw_base and aw_one (release, `--opt=size`) on master, master + C5 and master + shared; the swap probe and mutants, derived_test, the core and engine derive tests | `.tmp/aw0c/`, `.tmp/wt-aw0c` (no held file) | Deltas reported. **Done** (2026-11-26, BOINK_TASK_WRITES "AW0c result"). Two shared forms, both keeping K1 and C5 exactly: S1 `Hold([Derive(..), Await(..)])` (nested union) and F `Hold(kind, key, pending, get, start)` (flat). Neither saves bytes: on the six sizes apps C5 +4,152 B, S1 +7,052, F +7,101 (stress +1,367 / +2,325 / +3,890; todomvc +1,330 / +909 / +1,636; widgets +513 / +1,143 / +520). S1 puts stress, jsbench and shared over budget, F stress. AW0b's todomvc +2,233 and widgets +3,893 came from a C5 tree with a pre-EW1 `Lift.roc`: on this master C5 keeps all six apps within budget (stress by 114 B). Swap test 0/10/3/0 on both forms, core 94 tests, derived_test, engine `op DERIVE` tests pass. Recommendation (a), separate variants; the user decides (06) | AW0b |
| X2b | Core `Io.writer` and `Io.effects`; `compile.zig` `>path` and `>a+b` tokens to a writer list of H1 set ids; `roc_access` maps `mode >> 8` to a set id; desktop and DVUI the same; handlers and effect nodes share it (BOINK_TASK_WRITES 5) | `packages/core/`, `hostlib/engine/`, adapters | As BOINK_TASK_WRITES 5. **Done** (2026-11-27, BOINK_TASK_WRITES "X2b result"): core `Writer(a)` (`Writer.of`, `write!`, `defer!`, `read!`, `when!`) over `Io.writer_access`, and `Io.effects` (user decisions after Y0b: `Writer` in place of `Io.writer`). `compile.zig` `writersOf`: writer tokens among a handler's labels (its event's first act) or leading a task node's `b` give one set per token when the template compiles (a group one set), kept as a `WIDS` record whose value (bits 32 and up) is `Handler.reply` or `Sub.deps` and is the empty own set (Y0b.5); `writerSet(w, tag)`. Web `roc_access`, DVUI and desktop `Host.write!` split the mode and use `writerSet`; a defer keeps its writer's set; a web child task keeps its parent's set (as desktop and DVUI did). Tests: engine (`engine_writers_test.zig`, `compile_html_test.zig`), web e2e `writers_test` (calls 0, 1, 2, 1, 5), DVUI and desktop sched `writers` (seeds 0 to 20, parity); mutants killed. Sizes: +529 to +561 B per web app, all host code, within every budget (`outer_tpl` 45 B under), over 3.3's inferred +150 to +300 B; by function in the result section | Y0, H1 |
| AW1 | Core: the await carrier C5 (BOINK_TASK_WRITES 4.3; it replaces the old `Ctx.Send` `Settle`, which AW0 found cannot be built), `View` and `Template` support, `Html.await`, `View.render` shows pending, `TestHost` settles from a script | `packages/core/`, `packages/html/`, `platforms/web/` | L3 test app, render law, live 0 | **Done** (2026-11-27, BOINK_TASK_WRITES "AW1 result"): `View.Await`, `View.await` (the task gets `Io.effects`), the `Lift` arm, op 17, `Template.lower_await` and `settled`, `Law.settle_roots`, `Html.await`, `Host.settle!` declared (AW2 defines it); `TestHost.settle!` and `awaits`, the law per settled block. `tests/e2e/await_block_test.roc` (14 steps, law at each) and `await_swap_test.roc` (0, 10, 3, 0). Template apps +0 B. Sizes on `5940965` (V1's budgets): `counter` +238, `jsbench` +356, `stress` +1,367, `shared` +348, `widgets` +513 within; `todomvc` +1,347 (AW0c's growth to the byte), over its budget by 153 B; the user raised the `todomvc` and `stress` budgets to measured + 1 %, rounded up to 64 B (121,664 and 149,632 B; 2026-11-27); committed 45fefae on 1fabf5a, gates rerun there. Allocation limits pass: the check flavor boxes the law render of a settled part (unboxed it joined every text hole's lambda set: `todomvc.add` +2 calls, `stress.inc` +5) | AW0, X2 |
| AW2 | Engine and hosts: the await op, the settle reply kind on web, desktop, DVUI; cancel on key change and block free | `hostlib/engine/`, hosts | A key that changes 3 times gives 2 cancels and 1 settle; no settle after a block free | **Done** (2026-11-27, BOINK_TASK_WRITES "AW2 result"; base `4cae492`): engine op 17 (`awaitKey`, `settle`, `lawPage`), the pending block owns the task (web `startAwait`, desktop and DVUI `ACT`), so a new key, a `show`, a free cancel it and its `io.run!` children; a settle for a block that is not the live pending part is dropped and reported (`await_swap_test`'s `accept_stale` now caught); `roc_settle` on web, desktop, DVUI; desktop and DVUI lower with the new `Template.lower_await_checked`; record mode keeps a start's act; `scripts/hosted-check.py` in the host builds. Tests: `engine_await_test.zig`, `tests/e2e/settles_test.roc` (starts/settles/settle calls 7/4/2, 1 compile, tasks 0 after the `io.run!` child's cancel, focus, each, nested, hidden: no settle, law ok), DVUI and desktop sched `awaits` (parity). 11 mutants killed, 1 equivalent. All gates pass but `sizes`: every web app +731 to +874 B (engine; host object code +1,605 B), 6 over budget (`counter` by 260, `jsbench` 95, `shared` 59, `outer_tpl` 33, `jsbench_tpl` 10, `todomvc_tpl` 713); budgets not edited, the user decides | AW1 |
| AW2c | (AW2 open item, 2026-11-27; BOINK_TASK_WRITES AW0.6 row 10) Settled parts compile on every settle. Cache the compiled part by op codes and static texts, as K2's child does (`deriveChild`, `nextTable`), so a retried or re-keyed await with the same shape does not compile again. Measure the compile count and engine bytes | `hostlib/engine/` | settles_test: a second settle with the same shape compiles 0 times; engine bytes; all AW2 gates **Done** (2026-11-27, BOINK_TASK_WRITES "AW2c result"; base `231c8ab`): `settledPart` looks for an entry of the await slot whose table has the same shape (K2's `sameShape`: codes, `n`, static texts; no handler, list, switch, subscription, derive or nested await), keyed by a hash of the shape; the reader ops call the table of their own block (`Kind.settled`, the table in its `key`, dropped at its free); the entry keeps its own reference and lives as a switch branch's (UNUSED_MAX). Shared with the derive child: `partEntry`. Compiles in `settles_test` 5 -> 3 (`#lang` back to "en" and "fr": 0). 6 mutants killed. Release web host object: engine code +716 B (about +160 B in an app with no await). No host code | AW2 |
| AW3 | boink: `{#await}`, `{:then}`, `{:catch}`, `{#await t then v}`, `key=`; default key from the bindings of `t`; `boink explain` shows the key read set. Owner: the boink session | `zig/boink/` | Goldens; an e2e test of search, error and retry. Done (2026-11-27, BOINK_TASK_WRITES "AW3 result"; base `a29219c`): boink parses the four forms and `key=` (9 error goldens), emits `View.await` and op 17 (`boink_start`, part functions with their own tables, nested awaits); the default key is `Str.inspect` of the field names the task reads. `ops` takes a second argument, the platform's settle (`Template.settled_await`, `settled_await_checked`; web and desktop flavors; macOS settles nothing). `boink explain` gives each key's read set and marks the holes and handlers of a part as all (a part is lowered from its view at the settle). LSP completion and hover; tree-sitter grammar. `examples/search_tpl` with `tests/e2e/search_tpl_test.roc` (a new key cancels the old task, the settle calls only the part's 2 holes, catch, retry, law at every step). 6 mutants killed. Template apps +0 B; every size equals the record. `devSwap` op 17 is a separate hunk (`.tmp/aw3/devswap.patch`, 6 engine lines), not applied | AW2 |
| AW4 | Docs: `docs/TEMPLATES_DESIGN.md` 4.3, README | docs | Links checked. Done (2026-11-27, BOINK_TASK_WRITES section 5 row AW4): TEMPLATES_DESIGN 4.3 has the `{#await}` rows as built, a rules table (start, cancel, settle, kept parts, stale settle, render law, sets, retry, dev mode) and a limits table that points to AW5 and AW6; README "Promises: `{#await}`"; `docs/dvui/TEMPLATES.md` (`AWAIT TARGET`) and `docs/BOINK_MACOS_HANDOVER.md` (the pending part stays) say it is not supported there yet; BOINK_TASK_WRITES 4.3 takes the AW2c and AW3 results. Every relative link and anchor of the touched files checked | AW3 |
| AW5 | (AW3 open item, 2026-11-27; BOINK_TASK_WRITES AW3.4) The holes of a settled part read all and its handlers write all, because the part is lowered from its `View` at the settle. Give a settled part its own read and write sets (from boink's part template, or from the lowering), so a write outside the part calls none of its holes. Done (2026-11-28, BOINK_TASK_WRITES "AW5 result"): option B2 of `.tmp/design/aw5-aw6.md` (decision D1). boink writes label scopes and handler labels into each part view: the part root in `/@part`, absolute scopes, a scope for each direct text hole, handler labels (`click /retry`, `/` for writes-all). `search_tpl_test`: `inc` 4 to 2 hole calls, Retry 5 to 2. The engine test (B4) shows that a scope around a text hole between static texts keeps the HTML tree. settles_test unchanged (L3). Apps with no await +0 B. Only `zig/boink/src/gen.zig` changed; an engine test, no engine code | `packages/core/Template.roc`, `zig/boink/`, `hostlib/engine/` | settles_test: a write the part does not read calls 0 of its holes; render law; sizes. Gate taken (D2): `search_tpl_test` `CountCalls` 2, `RetryPending` 2 | AW3 |
| AW6 | (AW3 open items, 2026-11-27; BOINK_TASK_WRITES AW3.4) `{#await}` is an error in components, on DVUI and macOS, and in an `{#each}` item whose task reads the item. Design first (a component's place and an item's env at the start; the DVUI view lowering's settle path), then build. Owner: the boink session with the desktop session for DVUI. Design: `.tmp/design/aw5-aw6.md` 4. Step 6.5a done (2026-11-27): `{#await}` on the macOS schema is the error `AWAIT TARGET`, from the new schema field `awaits` (false for macOS and DVUI), not a pending part that never settles; unit test "await target (AW6.5a)"; the `target_macos` goldens are unchanged. Step 6.1a done (2026-11-28, BOINK_TASK_WRITES "AW6.1a result"): `{#await}` in DVUI templates (`.awaits = true` for DVUI): the view has `Await` in a scope of its key's read set, the part views have the AW5 labels; unit test "await on dvui (AW6.1a)", golden `tests/boink/target_dvui_await` (roc check, roc test, `loads.txt` on the DVUI host: law after each step). An item task stays `AWAIT TASK`. Step 6.1b done (2026-11-28, BOINK_TASK_WRITES "AW6.1b result"): `examples/dvui_tpl/search` and its script `search.txt` in `dvui-tpl` (`expect calls`, counters and the law after each step: an unrelated write 1 call, a part's field 1, a part handler that restarts a nested `key=` await 2, a key change that cancels a slow task, a `{:catch}` settle, the short form, `Ctx` handlers in a pending and a settled part writing all, an await in `{#if}` hidden while its task runs), and `loads.txt` of the golden in `dvui-tpl`; mutant `startAwait` with no `ACT` killed. Step 6.4 done (2026-11-28, BOINK_TASK_WRITES "AW6.4 result"): a read-only `{#each}` over a part value (place root `part`, keys read set 0) in the op lowering and the DVUI view lowering; writes, `drop`, `bind:`, `select=`, `window=`, `ctx` in its item are `AWAIT EACH`; unit test "await each (AW6.4)", goldens `tests/boink/await_each`, `tests/boink/target_dvui_await_each`, 4 error goldens `err_await_each_*`; `search_tpl_test` (a write after the settle calls no keys hole and no item hole). Step 6.2 done (2026-11-28, BOINK_TASK_WRITES "AW6.2 result"): a task that reads an `{#each}` item, its index or `selected` binds them at the start (D3) from the start box's call (model, env) in the op list; the default key has the item paths the task reads (`Str.inspect(row.q)`); in a part and on DVUI it stays `AWAIT TASK`; unit test "await item (AW6.2)", golden `tests/boink/await` (an item task reading `u.id`), `examples/rows_tpl` with `tests/e2e/rows_tpl_test.roc` (3 starts, a drop cancels 1 task with no stale settle, a swap starts nothing, a field the task reads restarts only its row; law after each step); 3 mutants killed. Step 6.3a done (2026-11-28, BOINK_TASK_WRITES "AW6.3a result"): the settle interface for components, D1 by the measured ladder (decision U1): every component's `ops` takes a 5th parameter, the settle (`_boink_settle!` when nothing in it settles), and the parent gives it the settle of its own `ops` (`boink_comp`, `boink_list`, `boink_tmpl`); parts_tpl and the m2 app +0 B; goldens `m2/Shop.roc`, `m2/Counter.roc`; unit test "component settle (AW6.3a, D1)"; `web/size/parts_tpl.wasm` is a recorded row with no budget in `scripts/perf-record.sh`. Steps 6.3b, 6.3c and 6.3e done (2026-11-28, BOINK_TASK_WRITES "AW6.3 result"): `{#await}` in a component on html; the task reads state and props (the prop names in the default key, U2); the task, the starts, the parts and their tables take `scope, props`; a component's parts read all (U3), their handlers masked by `scope.modes`; DVUI keeps `AWAIT COMPONENT` (narrowed message); unit test "await component (AW6.3)", golden `tests/boink/await_comp` (a Parent with two Child uses, one in an each; roc check, roc test with per-use keys and the law), `examples/comps_tpl` with `tests/e2e/comps_tpl_test.roc` (mount 3 starts, `a.q` restarts use 1 only, `title` use 2 only, `a.n` 0 starts, a drop cancels 1 task with no stale settle; law after each step). Step 6.3d done (2026-11-28, BOINK_TASK_WRITES "AW6.3d result"): `{#await}` in a component on DVUI; `AWAIT COMPONENT` removed from `analyseAwait` (no target rejects it; golden `err_await_component` removed); the component's view needs no other change (its parts read all, the use's place scope gives the labels); unit test "await component (AW6.3)" compiles the DVUI case; golden `tests/boink/target_dvui_await_comp` (module, map, explain, roc check, roc test) with `comps.txt` in `dvui-tpl`, example `examples/dvui_tpl/cards` with `cards.txt`; 3 mutants killed. Open: 6.5b (macOS host). An item task in a part is done (AW9 9.2), and on DVUI (AW9 9.3, boink part; the DVUI example `examples/dvui_tpl/rows` is the desktop session's) | `zig/boink/`, `packages/core/`, `platforms/dvui/` | An await in a component, in an each item and on DVUI each passes an e2e or sched test; render law | AW5 |
| AW8 | (AW6.1b findings, 2026-11-28) Better error hints: NAME CLASH for a part value named like a generated name (`d`) names the generated name it collides with and suggests another; ONE ROOT for a pending part with two roots suggests wrapping them in one element. Owner: the boink session, after AW6.2 | `zig/boink/` | Two error goldens. **Done** (2026-11-28, boink session): a binder of the template (part value, item, index, key, constant) with a generated name is NAME CLASH "`d` is a name of the generated code (the item depth parameter of the hole functions): name the value differently, for example `d_value`." (each of `model ctx m env d ev scope props` has its role; a `boink_` name has its own message); a handler parameter with a generated name names the role too and suggests `<name>_arg`. ONE ROOT (every body that must be one node: await parts, `{#if}` branches, `{#key}`, an each item) gives the number of roots and "Wrap them in one element, for example `<div>...</div>`." Goldens `err_await_name_d`, `err_await_two_roots`; no other golden changed. 2 mutants (each hint reverted) killed | AW6.2 |
| AW9 | (AW6.2 open items, 2026-11-28) An item task in an await part and on DVUI is still `AWAIT TASK`: the view's start knows no model and env. `Template.lower` and `TestHost` run the view, whose item-task start is a no-op, so the check host does not start item tasks. Design first (core: give the view's start the model and env of its call, as the op list's start box has); then boink lifts the error | `packages/core/`, `zig/boink/`, `platforms/dvui/` | rows_tpl's item task in a part, on web and DVUI; a TestHost test that starts an item task; render law; sizes. Design: `.tmp/design/aw9.md` (option A, steps 9.1 to 9.4). 9.1 done (2026-11-28, BOINK_TASK_WRITES "AW9.1 result"): `View.Await`'s start takes `(s, List(U64), U64, ...)` as `Ctx.Act`; `await_box`, `Lift` (real depth) and `TestHost.settle!` pass the model and env; boink's await code follows with no change in behaviour; `await_block_test` starts raw item awaits in a flat and a nested each. 9.2 done (2026-11-28, BOINK_TASK_WRITES "AW9.2 result"): `boink_start` binds every task at the start from the call's model, env and depth (model-only tasks too: no `io.read!`); an item task in a `{:then}`/`{:catch}` part compiles (its part start passes the call's env); the view's start of an item task is a real start (no no-op); `boink_aw` has one form; `AWAIT TASK` stays for DVUI items. Tests: golden `tests/boink/await` (an each in a part, an await in a part in an each), `err_await_task` is the DVUI case (run.sh), `rows_tpl_test` with a nested await in each row's part. 9.3 boink part done (2026-11-28, BOINK_TASK_WRITES "AW9.3 result"): an item task compiles in the DVUI view lowering (root and in a part); the label scope of an item task's default key in a view is the paths its task reads (`/rows.q`), not the list around it; `AWAIT TASK` is a guard that no template reaches, and its golden `err_await_task` is gone. Tests: unit test "await item (AW6.2, AW9.2, AW9.3)", golden `tests/boink/target_dvui_await_item` with `items.txt` in `dvui-tpl` (3 rows, a nested item task in each `{:then}` part, each bound to its own row; an item field the task does not read calls only its label; swap starts nothing; drop cancels an outer and a nested task; law after each step). 9.4 done (2026-11-28, BOINK_TASK_WRITES "AW9 result"): docs (README limits row, BOINK_TASK_WRITES 4.1 and 4.3 rows, the AW6.2 comment in `lowerAwait`); on the html op list a write of `rows[].n` calls the key hole once, with no start (checked on `examples/rows_tpl`); known gap: the owner of a nested task is not tested on web (needs a host-side check). 9.3 DVUI example done (2026-11-28): `examples/dvui_tpl/rows` with `rows.txt` in `dvui-tpl` (`build.zig` `addDvuiTpl` entry `rows`): 3 rows with an item task and a nested item task in each `{:then}` part (one `{:catch}`), each bound to its own row; `bump` (a field no task reads) 1 call in a pending row, 2 in a settled row, no start; a reorder through a named `rotate` (a plain write, not `swap`: SW1) 11 calls, no start; `edit` of `q` restarts that row's task, then its nested task; drops cancel a running outer and nested task (`canceled=7 dropped=7`); law after each step; mutants (start binds item 0, no item-path key scope) killed | AW6.2 |
| CI3 | (AW9.1 finding, 2026-11-28) `scripts/ci.sh` passes the fixed port 8790 to l3-sets, which also uses 8791 and 8792; a server another agent leaves on one of them fails the step. Pick free ports (or fail with a clear "port in use" message) for l3-sets and the other port-taking steps | `scripts/ci.sh`, `scripts/l3-sets.sh` | A step run with 8791 held passes, or fails naming the port | Done (2026-11-28): `scripts/free-port.sh [COUNT [BASE]]` prints the first run of COUNT free ports on 127.0.0.1 from BASE (a bind test); `--check P [COUNT]` exits 1 with "port N is in use (pid P)". `scripts/ci.sh` picks the ports when a step starts: `-De2e-web-port` for e2e-web-1/2, spec-web, e2e-templates-1/2 (from 8788), l3-sets (3 ports from 8790), dev-web (2 from 8796). l3-sets, dev-web, e2e-web, boink-e2e and spec-web check their ports first, so a run by hand with a held port fails naming it (before, a foreign server on the port could answer the tests). Not changed: scripts/e2e.sh and bench.sh (not ci steps), release.sh (`RELEASE_PORT`) |
| AW11 | (AW6.3 design finding, 2026-11-28, inferred) `boink_raw` lowers a plain Roc view inside a boink template with `Template.lower(r, boink_cx)` (gen.zig:5861), whose settle is a no-op (Template.roc:72), so an `Html.await` in that view never settles. First a test that shows it; then pass the template's settle to the raw lowering (core `Template` and boink `boink_raw`). Owner: the boink session (core already has `Template.lower_await` and `lower_await_checked`, so the fix is likely in `boink_raw` alone; a core change goes to the desktop session) | `zig/boink/src/gen.zig`, maybe `packages/core/Template.roc` | An e2e test: an `Html.await` in a raw view in a template settles; law; sizes equal. Done (2026-11-28, BOINK_TASK_WRITES "AW11 result"; base `37eb364`): `boink_raw` lowers a plain view with `Template.lower_settle(view, boink_cx, boink_settle!)`, the settle of the template's `ops`; a template with a plain view threads the settle to it. A core change is needed (the lowering's settle took a table, and the template's settle takes a part view): `.tmp/aw11/core.patch` for the desktop session (`Pf.settle!` takes the part view, `table_settle` keeps the old meaning for `lower_await` and the settled forms, new `lower_settle`). Only the golden `m2/Shop.roc` changes. Test `tests/e2e/plain_await_tpl_test.roc` (`examples/plain_await_tpl`, e2e-templates part 2): fails on the base at the mount, passes with the fix; mutant (back to `Template.lower`) fails. Sizes not measured: the permission check denied `scripts/perf-record.sh sizes` | AW9 9.1 |
| AW12 | (AW9.3 finding F1, 2026-11-28) A `{:then}` or `{:catch}` hole inside an `{#each}` that reads only the part value is in the list's scope (`/rows`, from `enclosingBits`), not in `/@part`. So every item write calls it. Give such a hole the part scope (the part value and the item paths it reads), on html and DVUI. This changes every part inside an each, so first count the calls in `rows_tpl_test` and `items.txt`. Owner: the boink session | `zig/boink/src/gen.zig` | A write of an item field that a part hole does not read calls no part hole (rows_tpl_test, items.txt); render law; sizes equal. Done (2026-11-28, BOINK_TASK_WRITES "AW12 result"; base `fc13b92`): `PartInfo.each_base` (the depth of the eaches around the await); in a part, `enclosingBits` counts only the eaches in the part. A part hole reads the item by its bound paths (`/rows.n`); one that reads only part values is in `/@part`; an index or a whole item keeps the list bit. html part views and DVUI the same. rows_tpl: a bump of a settled row calls 10 before, 6 after (the old app); the app now has a `tick` (a field only the part reads): bump 13 to 7, tick 8. rows.txt: bump 2 to 1, rotate 11 to 9; items.txt (a new part hole `{row.n}`): bump 2, swap 11. Golden changes: `await` (Users.roc, Users.explain.txt), `target_dvui_await_item`. Mutants m1 to m3 killed. Finding F1: an index hole is stale after a drop self (not new) | AW9 |
| AW13 | (AW9.3 finding F2, 2026-11-28) On DVUI, a write of one item field calls every hole of that item: the item holes carry the list bit (`/rows /rows.x`, see `labels.txt`, `todos.txt`). Since AW9.3, only the await key leaves the list bit out (`AwaitInfo.scope_deps`). Find if item holes can use their bound paths alone, as the await key does, so that a write of `rows[].n` calls only the holes that read `n`; keep a write of `rows` or `rows[]` reaching them. Owner: the boink session, with the desktop session for the DVUI engine's `overlaps` | `zig/boink/src/gen.zig` (`viewScope`), DVUI goldens | A DVUI script: a field write calls only the holes that read the field; render law; dvui-tpl; sizes equal. Done for DVUI (2026-11-29, part A on `5a4dd15`; design `.tmp/design/aw13.md`; docs/BOINK_TASK_WRITES.md "AW13 result"): in the view lowering `readSet` gives a hole its bound paths alone (`/rows.n`, not `/rows /rows.n`); a whole item still reads the list (`/rows`), an index `rows#`. The keys, `select=`, `each_with`, `{:else}`, `{@render}` and component props keep `enclosingBits` (the keys for the stored mark, mutant M5). The engine is unchanged. Calls: `todos.txt` toggle 5 to 4 (script 73 to 70), `labels.txt` toggle 2 to 1, `rows.txt` and `items.txt` edit 2 to 1, `index.txt` flip 22 to 18; new whole-item hole in the rows part (`{Str.inspect(row)}`: bumps 1 to 2, rotate 12 to 14). Goldens changed: `target_dvui_labels`, `target_dvui_await_item`, `target_dvui_window`, `target_dvui_anim`; every web and macOS golden byte-identical; sizes equal the record. Part B (the same rule on the op list: html, macOS; no engine change) is a separate patch; it lands when the desktop session agrees. Part B built (2026-11-29, on part A; BOINK_TASK_WRITES AW13.8): `readSet` has no gate, so the op list's `b` masks lose the lists too. Calls: `rows_tpl_test` BumpCalls 7 to 1, TickCalls 8 to 1; TodoMVC template edit 10 to 6, Escape 9 to 7. Goldens: 34 files in 19 web and macOS cases (`target_macos` `Gallery.roc`; `target_macos_window` byte-identical). Sizes: outer_tpl and todomvc_tpl -1 B, every other row equal; `perf/sizes.tsv` updated. Gates: boink-test, boink-lsp-test, e2e-templates-1, e2e-templates-2, e2e-web-2, macos-engine, sizes. The shared read set of one element's holes is row SC1 | AW9 |
| AW14 | (AW6.3d finding, 2026-11-28) On DVUI a component's handlers have no write labels of their own (`boink_on(scope, props, "click", ...)`: the component does not know its place), so a write of `n` in one use calls 10 holes, the key holes among them. The use's labels must reach the component. Design first: `.tmp/design/aw63.md` 2.5 planned labels on `boink_scope_N` under D2, but AW6.3a kept D1, so the labels must come through the ops parameters or the props. Owner: the boink session **User decision (2026-11-29): D2, after LC1** (analysis `.tmp/design/aw14-concept.md`, measured prototype `.tmp/design/aw14-d2.md`): the component writes relative labels and the engine resolves them under a write base; D1 (`.tmp/aw14b/wt`) does not land. D2 needs a budget raise for counter and outer_tpl (prototype +207 B per web row), put to the user with measured numbers after LC1 | `zig/boink/src/gen.zig` | A DVUI script: a write in one use calls only that use's holes; render law; sizes equal | AW6, LC1 |
| LC1 | (AW14 analysis, 2026-11-29; user decision: LC1 first, then D2) Label context crosses templates the engine compiles on its own: a switch branch, a settled await part and a derive child start a new Compiler with an empty scope (engine.zig `branchTemplate`, `addEntry`, `partEntry`, `childTemplate`; BOINK_WRITES W2 "a switch branch compiles alone"), safe for reads (empty = all) but a relative write label resolves at the root there (stale; probe `.tmp/aw14c/dvui-tpl-d2.log`). The SWITCH, AWAIT and DERIVE slots keep their label scope (and, for D2, the write base) and seed the child compile with it. Then component branch and part holes need not read all, and L3 relative labels are safe there | `hostlib/engine/compile.zig`, `engine.zig` | Engine tests: a relative write label in a branch, an await part and a derive child resolves under the outer scope (mutant: empty seed); the D2 probe with a handler in an {#if} of a component passes; sizes (a slot field; report) | - |
| BG1 | (AW6.3d finding, 2026-11-28) Generator bug, not an await rule: a template whose only text hole is an `{#each}`'s outer-fields hole (`0 => ""`) gets `boink_texts = \|boink_i, m, _env, _d\|` with `m` unused, and `boink build` fails on the warning. Name the parameter `_m` when no text hole reads the model. Owner: the boink session, with SW1b | `zig/boink/src/gen.zig` | A new golden with only an outer-fields text hole builds with `boink build`; no other golden changes. Done (2026-11-28, BOINK_TASK_WRITES "SW1b and BG1 result"; base `76e10c4`): `partTable` scans the root table's arms and names the model `_m` when no arm reads it; `env`, `d`, `scope`, `props` and the other tables needed no change (the use marks agree with the arm text in all 44 golden modules; keys and acts always read `m`). New golden `tests/boink/each_outer_only` (roc check, roc test); on the base `gen.zig` it fails (`Rows.roc differs`, and its output fails `roc check` on the unused `m`). No other golden changes | - |
| IX1 | (AW12 finding F1, 2026-11-28) A hole that reads an item's index (`{i}`) is stale after the items shift: `dropSelf` (engine.zig 2086-2134) only changes `blk.index`, and reconcile's early return skips the items; a `.shape` write, a hot item reorder and `applyEdits` (remove, swap, move, insert) also refresh only updated items. Web and DVUI. Design `.tmp/design/ix1.md` (option B): an index mark `# /rows#` before the each, the read path `<list>#` (one of the 63 bits), and `Block.moved` with a narrowed refresh of the moved items of a marked each; unmarked lists stay O(1). Owner: the desktop session (engine, compile, gen.zig hunk reviewed by the boink session) | `hostlib/engine/`, `zig/boink/src/gen.zig` | Web and DVUI tests: an `{i}` hole after a drop self, a swap and a plain reorder is fresh; render law; stress_tpl byte-identical; sizes. **Step 1 done** (2026-11-28, engine and compile; design `.tmp/design/ix1.md` sections 10 and 11): `Slot.ix`/`ix_bit` in its padding, the `#` index mark parsed before the no-sets shortcut, `reconcile` then `refreshMoved` for a marked each (`refreshIndex`: DEPS and KDEPS narrowed to the index bit, `IX_PASS`, `^` for inner eaches), `moved` set only for marked eaches (Q2); test `engine_index_test.zig`; +392 B on every web row (+489 B jsbench_tpl speed). **Done** (2026-11-28, steps 2 to 4 on 7eada6b; the gen.zig hunk goes to the boink session for review): `zig/boink/src/gen.zig` emits the index mark `# /rows#` (` ^` on an each between an outer each and a node that reads its index) before the stored mark, in the op list (op 7 `n` 1) and in the View lowering (DVUI, macOS, html part views, also in a component: `# /`); a hole, show, switch, await key or component prop that reads only the index reads `rows#` (`indexBits`, `indexRead`; `enclosingBits(bs)` leaves out the list of an each whose index `bs` binds); a hole that reads the item or a field keeps the list bit; past 64 paths an index path reads all; a handler that reads `i` gives no mark (stress_tpl byte-identical); `boink explain` prints `reads rows#` and a note on the keys row of a marked each (Q3). Goldens changed: `window`, `m2`, `target_dvui_await_item` (now with `{i}` in its part: swap 0 to 1 call, drops 3 and 2 with the shown indexes); every other golden byte-identical. Tests: unit test "index read (IX1)", the AW12 unit test (`/rows#`); new `examples/dvui_tpl/index` (`index.txt`: bump 2, drop self 10, swap edit 6, prepend edit 15, plain flip 22, shape prepend 17, with `{i}` in the item, an inner each (`# ^`) and a part); `examples/dvui_tpl/rows` has `{i}` (rotate 9 to 12, swap 0 to 2, drop 1 to 3); new `examples/index_tpl` and `tests/e2e/index_tpl_test.roc` (e2e-templates part 2: drop self of row 0 13 calls and of a middle row 7, swap 6, prepend 15, flip 19, an `at!(i, io)` task restarting on each shift, the law each step). Q5 probe: boink emits two structural reports for `rows = rows.append(a)` then `rows = rows.prepend(b)` in one handler, and on DVUI the engine check reports "a key of an each changed from "5" to "7"" (row ED1, not fixed here). Sizes: every row equals the record of 7eada6b | AW12 |
| ED1 | (IX1 step 1 finding, design Q5, 2026-11-28) Two structural edit reports in one handler (e.g. append then prepend): an item mounted by the earlier report reads its content from the final model at that report's index, so its fields can be wrong (seen: `rows.n` stale; IX1 fixes only its `{i}`). Check whether boink emits two such reports per handler and whether `edits_test` covers it; fix in `applyEdits`/`mountRange` | `hostlib/engine/engine.zig` | An engine test and a template script with two edits in one handler; mutant killed; sizes | IX1 |
| SC1 | (AW13 design Q5, 2026-11-29) In the view lowering the holes of one element share one read set (`viewScope`): the element's scope is the union of its holes' sets. So `<button>{row.name}: {row.n}</button>` is in `/rows.name /rows.n`, and a write of `rows[].n` calls both text holes on DVUI (golden `target_dvui_window`, `Rows.explain.txt`: `scope  <button>  reads rows.name rows.n (text and text share it)`). The op list gives each hole its own mask. Find if a view hole can have its own scope (a label scope per text hole, as AW5 does in a part view) at no size cost; measure the calls of `window.txt` | `zig/boink/src/gen.zig` (`viewScope`), DVUI goldens | A DVUI script: a write of one field calls only the holes that read it in an element with two holes; render law; dvui-tpl; sizes equal | AW13 |
| AR1 | (SW1b (c) finding, 2026-11-28; low priority) Arm reports in the view lowering: `Template.lower` gives every On an empty `b`, and `compile.zig` `armTables` reads `#b` tokens only from `b`, so DVUI handlers with arms take the static set. Needs a core change; it saves nothing on today's scripts | `packages/core/Template.roc`, `zig/boink/src/gen.zig` | DVUI edit steps' calls equal or fewer; sizes | SW1b |
| RP1 | (SP3e request, 2026-11-28) `roc-playwright` (0.15.1) lacks `Page` `set_viewport_size`, `emulate_media` and the mouse wheel. SP3e works around them with `Missing.call!`, a raw protocol frame (id 7001). roc-playwright is a third-party package (`github.com/niclas-ahden/roc-playwright`), with no local checkout: adding the three needs an upstream pull request or a fork, which is the user's decision. Held until the user decides; the stand-in stays. Then: add the three, test with a local build, remove the stand-in from SP3e. Owner: the boink session, after the user's decision | `roc-playwright`, `tests/spec/Missing.roc`, `tests/spec/web.roc` | The SP3e checks pass with no `Missing.call!` frame 7001 | SP3e |
| AW10 | (AW6.2 finding, 2026-11-28) Roc inference gap: `h.id == picked` inside an await part fails `roc check`. Make a minimal repro in `.tmp/`; nothing filed upstream without the user's approval. Record the workaround in TEMPLATES_DESIGN 4.3 | `.tmp/`, docs | Repro, and a workaround documented | Done (2026-11-28, BOINK_TASK_WRITES "AW10 result"; files in `.tmp/aw10/`). Repro with no boink: `.tmp/aw10/repro/Repro.roc` (17 lines, `roc check`, nightly 2026-11-15: 2 `missing method to_str`). The gap is wider than the comparison: a function with no annotation that gives one record field to a function with a `where` clause and reads another field, called in a lambda of a second function with no annotation that also reads a field. In boink, any two fields of an item in a part's holes (`{h.name}` and `{h.id}` too). boink change: the texts of a part's tables are method calls (`h.name.to_str()`), so these holes type-check (golden `tests/boink/await_each_fields`; mutant killed). For a generic `<script>` function on an item field in a part: annotate it, or use a typed helper that takes the whole item (TEMPLATES_DESIGN 4.3). Not filed upstream |
| CI2 | (AW6.2 finding, 2026-11-28) `zig build e2e-templates` (24 tests) runs past the 600 s cap as one job. Split it: a part selector in `scripts/boink-e2e.sh` (boink session) and build.zig steps e2e-templates-1 and -2 (the desktop session lands them); ci.sh and the gate words follow | `scripts/boink-e2e.sh`, `build.zig`, `scripts/ci.sh`, `.tmp/briefs/rules.md` | Each part under 600 s; together the same 24 tests. **Done** (2026-11-28, `5519097` and the manager's build.zig and ci.sh commit): `BOINK_E2E_PART` 1 (16 tests, 175 s) and 2 (8 tests, 109 s); zig steps e2e-templates-1 and -2; ci.sh steps e2e-templates-1 and -2 | - |
| AW7 | (AW3 finding, 2026-11-27) 9 tree-sitter parse failures that already exist on `a29219c`. Owner: the boink session | `editors/tree-sitter-boink/` (grammar, `src/`, corpus) | 0 parse failures. Done (2026-11-27): a dotted name (`.at`, `.as`) is one token, so a method named like a template keyword does not end the expression (7 files: `ctx.at(...)`); an attribute takes any number of modifiers (`out:fly|global|always`, 2 files); `{#each}` options repeat, and boink reports a second one (EACH, `err_window_option`). No file excluded. Corpus 20 of 20, 129 templates with no ERROR or MISSING node; the Zed queries are unchanged. Mutant (no dotted-name token) fails the check | - |
| X0 | New `tests/e2e/effect_test.roc`, failing first: a key that changes 3 times gives 1 compile and 2 cancels | `tests/e2e/`, an example | The test fails on today's `task_of` (3 compiles. **Done** (2026-11-27): `examples/effect.roc` (the effect in a `show`; each task writes `started` and its key, defers `ended`, then waits) and `tests/e2e/effect_test.roc` (part 1): on the old `task_of` it failed with `Compiles(3)` (starts, cancels and keys right); on `Html.effect` 1 compile, 3 starts, 2 cancels, law ok | K1, A9 |
| X1 [C] | `View.effect`, `Html.effect` (4.2); `Html.task_of` goes; `View.task_of` is `View.effect`; `View.load` on `effect`; the 6 desktop sched apps move to `Html.effect`. Also (C4b finding, 2026-11-25): a `load`/`task_of` task node in a `switch` branch has no label scope around it, so its writes stay all (DVUI search typing stays at 5 calls); the effect branch takes the label scope of its parent | `packages/core/View.roc`, `packages/html/Html.roc`, `tests/desktop/sched/apps/*.roc` | X0 passes; desktop sched seeds 0 to 20 and `SCHED_CALLS`; DVUI search script unchanged; sizes: at most +200 B per app that uses `effect`, others equal; web; deskto. **Done** (2026-11-27): `View.effect` is op 6 with `n` 2 (one template, the task reads its key from the model at mount; node arg `" "`); `View.task_of` and `Html.task_of` are gone with no alias, `Dvui.task_of` is `Dvui.effect` (Html and Dvui keep the same names); `View.load` on `effect`. Label scope: the switch keeps the write set of the scope around it (`keys_deps`) and the engine compiles its branch with it in `Compiler.BRANCH_REPLY`, the set of a task node at the branch root (`compile.zig`, `engine.zig`; unit test in `compile_html_test.zig`). Calls: DVUI search typing 5 to 3 (sched and `search.test.txt`), lists query 6 to 2, checks blur 1 to 0; desktop sched seeds 0 to 20 and `SCHED_CALLS` (ticker 202) pass. Traces name an effect task `[task]` (was its key) and `expect tasks` shows `" "`; `TestHost.tasks()` still shows `" key"`. Sizes: +113 B in every web app, all engine code (the slot set and `BRANCH_REPLY`): over the row's "others equal" by +113 B per app, within every budget, kept by the manager's decision (2026-11-27) for the call drops; without the scope part the Roc side alone is +0 B for apps without `effect`. `perf/sizes.tsv` updated (BM1r) | X0 |
| X2 | boink `ctx.at(...)` writers (paths, names, groups, root `model`), the wrapper that gives the task `Io.effects` and its writers, writer tokens on element handlers and leading a task node's `b`; `<boink:effect key=...>` replaces `<boink:task key=...>`; the key's read set from boink; no `writes=` (X-plan) | `zig/boink/src/gen.zig`, `parse.zig`, goldens; `lsp_analyze.zig` | Goldens `m3`, `writers`; boink-lsp-test; `stress_tpl` calls equal or lower. **Done** (55d5901, BOINK_TASK_WRITES "X2 result"): 6 mutants killed (a write outside the writers is a `roc check` type error); `examples/writers_tpl` e2e hole calls 0/1/2/1/7/1; stress_tpl, TodoMVC, jsbench calls equal; sizes unchanged | X1 |
| X3 | Docs: README "Precompiled hole tracking" limit rows; signals doc E4 note | docs | - | K3, X2 |
| L0 | (user, 2026-11-26; revised the same day) Compare two sources of the real Model path tree of an L3 `.roc` app for `boink check`: (a) boink's own parse, the P3 script scan (`docs/TEMPLATES_DESIGN.md:281`, `:307`; another module's alias per Q4, `:572`) extended to the full path tree (nested records, list item types, aliases, imported types); (b) `roc glue` with a throwaway platform and our own glue spec that prints the type tree (as roux does, `docs/DEV-MODEL-KEEP.md:34`). Compare: code size and complexity in zig/boink, what each cannot resolve (aliases across modules, opaque types, type variables, tags), time per `boink check`, extra moving parts (a temp platform, a glue spec, the nightly's glue ABI), robustness to compiler changes. Pick (a) unless (b) is clearly cleaner; record the reason | `experiments/l3-check/`, `.tmp/` (no held file) | A comparison table and the choice, with the reason. **Done** (2026-11-26, section 13: (a), the script scan) | - |
| L1 | `boink check` (A): boink reads the real Model paths from the source L0 chose; every label in `Html.scope(...)` and `.writes(...)` of an L3 app must be a real path (a typo, or a stale label after a rename, is an error with the file and line) | `zig/boink/src/`, tests. Owner: the boink session (agreed 2026-11-26) | New error goldens; a mutant (rename a field) fails; TodoMVC and the L3 examples pass Done 2026-11-26 (`da57d39`, the boink session): `zig/boink/src/labels.zig` over the shared walk `typewalk.zig` (the LSP uses it too); goldens err_l3_scope, err_l3_writes, l3_nested, l3_not_checked; the TodoMVC field-rename mutant fails with "Did you mean"; 9 mutants killed; no output or size change. `examples/promises.roc` and `examples/review.roc` keep wrong labels on purpose (check-host demos): a CI step that runs `boink check` on L3 apps leaves them out | L0|
| L2 | `boink check` (B): a syntax walk of the common shapes: the field of a `Lens.new(\|m\| m.f, \|m, g\| { ..m, f: ... })` getter and modifier agree and lie under the scope label; the fields of an inline handler's record update lie under its `.writes`. Code it cannot read is "not checked", not an error. Not wanted: generated lenses or scopes for L3, or new user syntax (the user: L3 is not a priority; templates are the tool for writing apps) | as L1. Owner: the boink session | Goldens for each shape and for "not checked"; no false error on the L3 examples Done 2026-11-26 (`301cff1`, the boink session): `Lens.new` getter and modifier agree (LENS MISMATCH); a lens path is under the scope or the handler's `.writes` at each use; inline handler record updates (nested too) are under `.writes` or the scope; unreadable shapes are NOT CHECKED notes. Goldens l3_lens, l3_writes, err_l3_lens, err_l3_lens_scope, err_l3_update, l3_shapes_not_checked; 11 mutants killed; no new error on any example; no output or size change. Notes left: `scopes.roc` whole-list write under `rows[].n`; biglist `row_view` (L1 does not scan defs inside type blocks); the promises/review demos | L1|
| L1b | `boink check` scans defs inside type blocks (`Mod :: [].{ view = ... }`, as examples/biglist/BigList.roc), so their labels, lenses and handler writes get a place and are checked, not noted. After E5 | zig/boink/src/labels.zig, tests. Owner: the boink session | A golden with a type-block view (pass and error); biglist row_view notes become checks; no new error on the L3 examples Done 2026-11-26 (`5ffe12e`, the boink session): type-block defs (`Mod :: [].{...}`, `Mod := [...].{...}`) get the place of their uses; biglist row_view notes are now passing checks; goldens l3_type_block, err_l3_type_block; 8 mutants killed; no new error. Limit: nested type blocks are not read. | L2|
| DL | DVUI templates get labels: boink writes absolute-label scopes (`Keyed("\u(1)...")`) and handler write labels into the DVUI `view` it lowers (schema `.lowering = .view` in packages/dvui/boink.zon); no Dvui.roc, core, engine or platform change; D7 stays (no ops flavor) | zig/boink, examples/dvui_tpl, tests/boink, docs; 1 line packages/dvui/boink.zon (agreed). Owner: the boink session | todos template hole calls 131 -> about 73 (hand-written 76), counter 6; HTML goldens and web sizes unchanged; dvui steps pass; 5 mutants Done 2026-11-26 (`1246f1e`): todos 73 hole calls in 19 events (was 131; hand-written 76), counter 6; HTML goldens and the 12 web sizes unchanged; dvui steps pass; 5 mutants killed | E6|
| DL1 | (DL findings, 2026-11-26) (a) `<boink:every>` does not fire in the headless DVUI host, also with `sim`/`advance`, so a template's subscription scope is checked only by golden and `roc check`: a DVUI bug fix (allowed under the freeze); (b) `tests/boink/target_dvui_labels/labels.txt` runs only by hand (`zig build dvui-test -Dapp=... -Dscript=...`, as form.txt and typed.txt): put the three in a CI step (`dvui-tpl`) | `platforms/dvui/host/` (the headless timer), `build.zig`, `scripts/ci.sh` | A DVUI template with `<boink:every>` ticks under `advance` in a script; the three scripts run in CI; a mutant fails each Done 2026-11-26: the DVUI host had no `every` timer at all (only a script's `fire` reached it); `platforms/dvui/host/tasks.zig` now ticks `every` at the multiples of its period on a clock from 0 (`advance` in the simulation, in time order with the timers; each turn of the real host and the window loop, whose wait bounds count the next tick), data the tick's time in ms; labels.txt checks 0, 1 (1 hole call), 3 ticks; dvui-tpl runs form, typed and labels (60 s each); mutants: no tick, and one per script, fail dvui-tpl | DL |
| HP | (user decision 2026-11-26) `.boink` handlers start with an explicit parameter, `|e|` or `|_|`; the implicit name `event` goes away (`onkeydown={|e| if e == "Enter" {...}}`); a handler without `|...|` is a boink error with a fix hint. Write sets, labels, drop self, edits and DVUI lowering unchanged. The boink session migrates every `.boink` file, including the desktop's `examples/desktop/todomvc_tpl/TodoMvc.boink` and `tests/lsp`, in one commit. Owner: the boink session | `zig/boink/`, every `.boink`, `tests/lsp`, docs | boink-test; boink-lsp-test; e2e-templates; desktop-test-2 and desktop-test-3 (todomvc_tpl in sets, dev keep, dev specs); dvui-tpl; goldens and sizes unchanged except where the source text is in them | - |
| E8a | (user decision 2026-11-26, E8 as a proof of the architecture; design .tmp/design/e8-dvui-tween.md) `hostlib/engine/compile.zig` sets the animation bits for the `.tree` output too (today HTML only); T18 macOS needs it as well. First of E8 | `hostlib/engine/compile.zig`, engine tests | Unit tests for `.tree` anim bits; HTML output unchanged; sizes; web; desktop; DVUI Done 2026-11-26: the `.tree` branch of `element` sets `b.anim` from each static attribute (`animBits(name, value)`) and each attribute hole (`animBits(name, null)`), as the HTML branch does; the HTML branch is unchanged. 2 unit tests in `compile_tree_test.zig`, 4 mutants killed; no behaviour change until E8c gives the DVUI host a `leave` hook | H1 (holds compile.zig) |
| E8b | `dvui.Tween` (packages/dvui/Tween.roc): fade, fly, slide, flip, between, keyframes, custom; a typed `Frame`. Owner: the boink session | packages/dvui/Tween.roc | Its design's tests. Done (2026-11-26): `packages/dvui/Tween.roc`, exposed by `packages/dvui/main.roc`, the API of the design 2.1 and 2.2 with no change; 22 expects (the 4 wire texts of 2.2, the options, every `Frame` field in order, the 11 easing words, the modifiers, the 4 attach functions); `roc test packages/dvui` 180 of 180; `tests/dvui/typing` (in `zig build dvui-check`): `ok_tween.roc` checks clean, `bad_tween_frame_field.roc` (`alpa`) and `bad_tween_anim.roc` (`Tween.intro(Anim.fade({}))`) are a type mismatch at the argument; mutants (easing word, frame field order) fail expects (7 and 2 of 180); no web build input changes (`scripts/perf-record.sh sizes` not run in this step) | E8.0 (user decision) |
| E8c | DVUI host tween player: new `platforms/dvui/host/tween.zig` (play, outro to `Core.left`, revival, reduced motion), tree and drawing hooks, test verbs `expect tween` and `expect leaving`, `Dvui.roc` props | platforms/dvui/host/, packages/dvui/Dvui.roc | One script per Anim kind, revival once; mutants; dvui steps; sizes. Done (2026-11-26): `platforms/dvui/host/tween.zig` (spec parser, the 11 easings with DVUI's formulas and a compile-time check against `dvui.easing`, the player: plays at `easing(p)`, mirrored outros, the last outro of a block calls `Core.left`, reversal from the current progress, reduced motion with `always`); the engine adapter's `intro`, `leave`, `revive`, `onLeave`; the tree (`data-boink-*` no prop, `Flags.anim`, `Flags.leaving`, the dump skips leaving nodes); the draw (`widgets3.TweenBox` around every animated node, alpha, `dx`/`dy`, `height`/`width`; plays count as transitions, idle 0 frames; a leaving range is not hit, not a tab stop, not counted or drawn in a culled list); `Dvui.intro`, `Dvui.outro`, `Dvui.in_out` (`Dvui.transition` is taken); verbs `expect tween`, `expect leaving`, headless `motion` and `expect transitions`, DVUI `advance`, `expect walk_ratio`. `tests/dvui/scripts/tween.txt` (fade both ways, revival, fly, slide, custom, global, reduced motion, a bad spec) in `dvui-test-engine` and `dvui-test-walk`, `tween-walk.txt` (goldens, 100 plays at most 1.2 times the walk with none); `examples/dvui_tpl/fade` in `dvui-tpl`; 7 mutants killed. Headless DVUI host (ReleaseSafe `libhost.a`) +52,464 B, text +33,683 B, over the 10 to 20 KB estimate (no budget): the player and tree hooks about 16 KB (the spec parser inlined into `animSpec` 9.8 KB), script verbs 5.6 KB, engine leave and revive paths 4.4 KB, containers and rodata 2.9 KB; `expect tween` prints in integer fixed point (float formatting would cost 14.4 KB); web unchanged; `examples/dvui_tpl/todos` byte-identical. Decisions: design 9.1 | E8a, E8b |
| E8d | Schema `.engine = "dvui.Tween"` in packages/dvui/boink.zon, goldens, `examples/dvui_tpl/fade`. Owner: the boink session | packages/dvui/boink.zon, tests/boink, examples/dvui_tpl | Goldens; dvui-tpl. Done (2026-11-26; partial at c3393d3, the example gate came with E8c): `packages/dvui/boink.zon` has `.engine = "dvui.Tween"`, the 4 directive entries (`Tween.transition`, `intro`, `outro`, `animate`; `animate:` only on a keyed each item root) and the arg sets `anim` (`fade`, `fly`, `slide`, `custom`) and `animate` (`flip`), no `fold`. No boink code change. New golden `tests/boink/target_dvui_anim` (each built-in kind once, a `<script>` kind of type `Tween`, `\|global`, `\|always`, FLIP; explain rows end `(dvui.Tween)`; `roc check` on the DVUI platform). `tests/boink/err_anim_no_engine` removed: its hint test is the gen unit test "no animation engine" on a test schema. New unit tests: gen (E8 lowering and import), lsp_analyze (completion after `in:` on dvui: `fade`, `fly`, `slide`, `custom`, then a script function of type `Tween`); schema.zig: 2 assertions changed, the DVUI entries checked. `examples/dvui_tpl/fade` builds (`boink build`, `boink check`); its script `fade.txt` (`expect tween`, `expect leaving`) is in the `dvui-tpl` app list since E8c. Mutants (engine name `dvui.Twen`; `out:` missing; the `dvui.Tween` import not emitted): each fails the boink unit tests and `target_dvui_anim` | E8b |
| E8e | FLIP on DVUI (L3 prop `Dvui.animate_items`) | platforms/dvui/host/, packages/dvui/Dvui.roc | One FLIP script; mutant; dvui steps | Done (2026-11-27; E8 complete): the engine adapter passes the shared engine's `flip(anchor)` hook to the tree, so a refresh of a keyed each whose item template has `data-boink-animate` (`ANIM_FLIP`) calls it before its first insert, removal or move; the tree (`Flags.flip`, `places` from the last walk, `flip(anchor)` keeps the places of the marked siblings, `flipTo`, `placed`); `Player.flip` in `tween.zig` plays the `data-boink-animate` spec (`Tween.flip`, `0%{mx:1;my:1}`) with the delta `old - new` from the clock of the walk that draws its first frame, the old place including a running FLIP's offset (a move in flight starts from where the item is drawn); no move, or reduced motion without `always`, no play; one play per node (an intro or outro wins). `widgets3.TweenBox` gives the tree the new place before the offset and writes the drawn place; a FLIP started in a walk asks for the next frame (idle 0 frames). A leaving item stays in the flow (DVUI has no absolute place, design risk R5): it fades in place and the items after it move up when its outro ends (docs/dvui/TEMPLATES.md). `Dvui.animate_items : Tween -> Prop(s, w)`. Script prefix `dvui STEP` (headless prints `skip N:`). `tests/dvui/apps/tween_flip.roc` and `tests/dvui/scripts/tween_flip.txt` in `dvui-test-engine` and `dvui-test-walk` (a reverse of 2 items 20 px high: `dy=-20`, `-10`, `0` at 0, 100, 200 ms; a reverse in flight from 10 px: `-10`, `-5`, `0`; reduced motion; a leaving item in the flow); unit tests in `tween.zig` and `tree.zig`. 4 mutants killed (the delta sign, no `flip` hook in the adapter, no places written, the play's start held to the next tick). Walk ratio 1.09 to 1.10 (gate 1.2). Sizes: web unchanged; `todos` (no animation) the same section sizes and byte-identical `.text`; headless DVUI host `libhost.a` text +4,355 B (2,242,975 to 2,247,330), file +5,608 B (3,629,528 to 3,635,136). Gates: dvui-check, dvui-test-engine, -sched, -walk (25 apps), dvui-tpl, dvui-release; dvui-test-engine and dvui-tpl rerun on R1 (fa9c7c0). The first `dvui-test-walk` run had 15 apps (lists through tween_flip) exit 1 with no code change; all 15 passed on rerun. Probably the moment /home reached 0 B free, unconfirmed (the first logs were overwritten) | E8c |
| V0 | Probe for run-time write sets (docs/BOINK_RUN_WRITES.md): bytes per `if` arm report and engine bytes in a hand-edited TodoMVC template; does a DVUI template list with an edit statement update when DVUI drops kind 10 | `.tmp/v0/` | A table in docs/BOINK_RUN_WRITES.md. **Done** (2026-11-26, BOINK_RUN_WRITES 11: engine +1.3 to +1.5 KB, about 58 B per report line, about 2.1 KB fixed for the first `Ctx` act; DVUI list updates) | - |
| V0f | (V0 findings, 2026-11-26; BOINK_RUN_WRITES 11) Before V1: (a) encoding fix in RUN_WRITES 3.3: token 0 stays the static write set and the base set gets its own token (`#b<mask>`) before the arm tokens, so a host that ignores `#` keeps today's set (as written, an old host read the base as the whole set and refreshed nothing); (b) the V1 gate "+300 B" and the V3 gate "TodoMVC template at most +300 B" are not reachable (engine sketch +1,281 B, of which `compile.zig` +1,045; the keydown act alone about +1.9 KB of generated code): V1 starts with a size pass and sets its gate from the result, and V2 weighs one Ctx act table per module plus a shared report helper; a design subagent rewrites the V gates in RUN_WRITES before V1 starts; (c) DVUI forwards kind 10 (Q5), together with the rule that a missing edit report is trusted only after `run`, before DVUI builds templates from `ops` or gets `on_edit` (today the DVUI list updates through a full keys call, so no bug) | docs/BOINK_RUN_WRITES.md, then V1 to V3 | RUN_WRITES 3.3 and the V gates updated Done 2026-11-26 (`18f002a`, BOINK_RUN_WRITES 12): one act table per module (+34 B; the +1.9 KB was a second table, where LLVM inlined the act's helpers twice); `arm <mask>` lines 55 B (43 B with a shared helper); engine E2b (one app list `ARMSETS` of `u64`, equal tables shared) +769 B against the sketch's +1,281; `#b<mask>` tested: on today's host the calls equal the static set (8/12/12/11), on E2b 0/12/0/9; budget options in 12.5. | V0|
| V1 [E] | Engine: token 0 of a handler op stays the static set, `#b<mask>` the base set, `#<mask>` per arm; one app list `ARMSETS` of arm tables (equal tables shared); `arm <mask>` report word on kind 10; narrowed `DEPS` and `WPATHS`; "no edit report" trusted only after the base report (BOINK_RUN_WRITES 3.3, 3.4, 12) | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig` | Unit tests of 8 V1; mutants (ignore bit 0; no table compare); calls on every example identical; sizes per BOINK_RUN_WRITES 12.5 (default: engine at most +1,000 B); allocs; web; desktop; DVUI The budget numbers are the user's decision (06 relays BOINK_RUN_WRITES 12.5 before V1 starts). **Done** (2026-11-27, BOINK_RUN_WRITES 14): the arm tables are one record of `WIDS` per handler (`Handler.arms`, `armTables`), in place of a separate `ARMSETS` list; `record` keeps one of each record, which shares equal tables and is the memo of the arm joins (`joinArms`); `arm` is a word of `addEdit`'s list and parser; a missing base report or a report past the table gives the static set and `EDITS = 0`. `engine_arms_test.zig` and a compiler test; 3 mutants killed (no base check, no table compare, edits trusted without the base report). Calls: TodoMVC (s2 form, `boink gen --arm-reports`) 0/12/0/9, calc keydown `match` 2/6/11/2/1/8/1/0, render law 14/0 and 25/0; with reports off every gate equal: test, e2e-web-1/2, l3-sets, parity-web, desktop-host, desktop-test-1/2/3 (allocs), dvui-check, dvui-test-engine, dvui-tpl. Sizes: engine +991 B on the TodoMVC template (gate +1,000), `arm` word +112 B in an app that reports (gate +200); 9 of 10 web budgets were over (outer_tpl by 946 B, counter by 871 B; widgets under) and are raised under the user's V1 decision (2026-11-27; BOINK_RUN_WRITES 12.5 option B); `sizes --update`. Budgets not changed: the user's decision | V0f, X2b|
| V2 | Done (boink 0.17.0, 2026-11-27; BOINK_RUN_WRITES 15). Run reports on by default (`--arm-reports` removed). Each arm sets its bit in a `var $boink_a` mask; one `arm <mask>` report per act. A pure act returns `($boink_m, $boink_a)` and the op's act reports it, so `TestHost` still runs it (the view drops the mask); an act with a `Ctx` reports at its end; an act with an edit report and no arm sends the base report (`#b`). Not one act table with the `Ctx` for every act (12.3): `TestHost.fire_on` runs pure handlers only (15.2). Two field writes to one item, one after the other, are one item update with the field write set (2f). `boink explain` and the hover show `arm k` and `rest`. No reports on the view lowering (DVUI) or in a component. Bytes: an arm line -25 to +18 B; the first reporting act of a module +584 to +1,021 B (15.3); 2f: TodoMVC s2 rewrite +700 B (limit +720 B). calc_tpl hole calls with reports 2/6/11/2/1/8/1/0, TodoMVC s2 0/12/0/9. Owner: the boink session | `zig/boink/src/gen.zig`, `main.zig`, `lsp_analyze.zig`, `tests/lsp/client.py`, goldens (new `tests/boink/arms`) | boink-test; boink-lsp-test (handler hover with arm sets); e2e-templates; e2e-web-1/2; l3-sets; parity-web; dvui-tpl; desktop-host; desktop-test-2/3; sizes (jsbench_tpl +104 B, todomvc_tpl +698 B, recorded); 4 mutants (BOINK_RUN_WRITES 15.6) | V1 |
| V3 | Template TodoMVC keydowns as statements, option 2f (user, 2026-11-26; BOINK_RUN_WRITES 12.7); e2e `TODOMVC_KEY_CALLS` (key `a` 0, edit key `x` 0, Escape 9 hole calls; re-measure in a capped run first) | `examples/todomvc_tpl/`, `examples/todomvc/tests/`, `scripts/boink-e2e.sh` | calls; render law; sizes: rewrite at most +720 B, arms and engine at most +2,040 B, total at most +2,750 B (BOINK_RUN_WRITES 12.7); allocs. Done 2026-11-27 (BOINK_RUN_WRITES 16): both keydowns as statements (s2, 2f); new `key_calls_test.roc` with `TODOMVC_KEY_CALLS`; hole calls key `a` 11 to 0, Enter 15 to 12, edit key `x` 12 to 0, Escape 11 to 9, commit 11, drop 7 (render law 14/0); `TODOMVC_ADD_CALLS=15` removed (an add calls 12). Bytes +659 B (101,339 B): the 12.7 gates met (rewrite +700, arms and engine +1,648, total +2,348); budget raised to 101,376 B with the user's approval. **Done** (1fabf5a, boink session). The desktop copy of the template is not changed (16.6; row V3d) | V2|
| R0 | (docs/BOINK_HANDLER_BODIES.md 5; replaces V2m with R1) Probe: hand-write the Roc-block lowering (`var $boink_m`) of the TodoMVC keydowns and the calc_tpl keydown as a `match`; bytes per act with and without `var`; copy check (a list write under `var` stays in place, risk R-1); hole calls on the check host | `.tmp/r0/`, a section in BOINK_HANDLER_BODIES | The table in 5 R0; if writes copy, the fallback in 6 R-1 | - |
| R1 | **Done** (boink 0.16.0, 2026-11-27). Handler bodies are Roc blocks: Roc parses the control flow (`match`, `if`/`else if`, `for`, locals, `var`); boink keeps only the write leaves, `drop` and `select` (BOINK_HANDLER_BODIES 3); V's arms are runs. A token classifier replaces `parseStmt`; acts lower to `var $boink_m`; errors `WRITE`, `MATCH BRANCH`, `RETURN`, `NAME CLASH` for Roc binders; `write` and `run` rows in `boink explain` and the hover. The run reports and `#` tokens are behind `Options.arm_reports` (off until V1's engine). calc_tpl's keydown is a `match`; the stray `}` attribute of a multi-line handler is fixed. User (2026-11-26): yes to `match` and as much control flow as possible, no piecemeal parser | `zig/boink/src/` (gen.zig, lex.zig, parse.zig, lsp_analyze.zig), goldens, docs | As BOINK_HANDLER_BODIES 5 R1 | R0 |
| R2 | **Done with R1.** Docs for R1: TEMPLATES_DESIGN 4.5, 5.5, 5.8; BOINK_RUN_WRITES 3.1; CHANGELOG (boink minor version) | docs | Links checked | R1 |
| V3c | Second V app (user, 2026-11-26, via 06): `examples/calc_tpl/Calc.boink`, a keyboard calculator in template form. Flat model (display, acc, op, fresh, memory, error, history). One root keydown handler whose `match` on the key writes disjoint field sets; keypad `on:click` buttons as the control. Probe V3cp (hand-written arm tokens on the E2b engine) may run before V2 | `examples/calc_tpl/`, e2e calls test, `docs/BOINK_RUN_WRITES.md` (new section) | Hole calls per event, static against V (2f) in a capped run: digit, operator, `=`, `=` dividing by zero, Backspace, Escape, `m`, Shift (Shift 0, digit only `display` and `fresh` readers); release `--opt=size` app bytes with and without V; render law; anything 2f does not narrow; whether V labels `match` arms as it does `if` arms (if not, a finding that goes into V1/V2). Done (2026-11-27, BOINK_RUN_WRITES 17): the keydown is one `match` (R1) and each branch that writes is an arm (V2); new `tests/e2e/calc_tpl_test.roc` (e2e-web part 2 and e2e-templates) checks the hole calls of 14 keys: digit 2, operator 6, `=` 11, `=` by zero 2, Backspace 1, Escape 8, `m` 1, Shift and ArrowLeft 0, Enter 13 (static set 11 to 15); the page and the render law. Header comment fixed (it pointed to the `if` chain of 13). Mutants: the `m` branch also writes `error` (`m 2`) and the default branch writes the model (the static set) fail the count. Bytes as BOINK_RUN_WRITES 15.3 (88,733 B without reports, 89,662 B with); calc_tpl is not in `perf/sizes.tsv`. Gates: e2e-templates 22/22, e2e-web-2 | V2 (V3cp: none) |
| V3d | (V3 follow-up, 2026-11-27) Bring the desktop copy `examples/desktop/todomvc_tpl/TodoMvc.boink` to V3's 2f statement form (its "a copy" comment is wrong since 1fabf5a). Owner: desktop session | `examples/desktop/todomvc_tpl/` | desktop-host, desktop-test-2, desktop-test-3 (rebuild `zig-out/bin/boink` first). **Done** (2026-11-27): byte-identical to the web template; desktop sets hole calls 520 to 306 | V3 |
| V4 | Docs for V1 to V3: writes doc 3.4, 8, 10; TEMPLATES_DESIGN 4.5, 5.11; `docs/BOINK_COMPARISONS.md` 2.1; CHANGELOG | docs | Links and line numbers checked. Done (2026-11-27): BOINK_RUN_WRITES 3.4 as built (a table with the check of each rule), 3.2 points to the built form, 8 (every V row done with its commit; rows V3c and V3d), 10 (copied here; all done), section 2 pinned to `2ac0ad4` and three stale line numbers fixed, 16.3 budget text; TEMPLATES_DESIGN 4.5 (two act tables, explain rows, 2f in V3) and 5.11 (22 e2e tests); BOINK_COMPARISONS 2.1 "Write precision" (built; TodoMVC 0/12/0/9/11/7 against L3 6/12/10/9/9/7; calc counts) and 2.9 row 1 status; CHANGELOG entry given to the manager | V3 |
| H0 | The synthetic app generator: wide 1,000, deep 1,000, wide 10,000 places (L3 nested scopes), a script of 100 writes each; today's calls | `experiments/h0-places/` | Calls recorded per shape. **Done early** (2026-11-25, 9.13: it touches no shared file); wide 10,000 did not build in 1,500 s | X3 |
| H0a | Allocator bug (H0 finding 1): on both web hosts an op list of more than about 1,450 ops loses its tail (wide1k mounted 199 of 1,000 places; `roc test` has all 7,312 ops). Turning off in-place growth of large blocks (`hostlib/alloc.zig:744`, `largeGrowInPlace` at `:614`) hides it. Find the fault, fix it, add a test that fails without the fix | `hostlib/alloc.zig` and its tests | A unit test with a large growing block; the wide1k H0 shape mounts 1,000 places without the probe patch; render law; web sizes stated; desktop; DVUI. **Done** (2026-11-25): the fault was a stale pointer, not the growth. `hostRealloc` kept `r = U(u)` (a pointer into the unit table) across `largeGrowInPlace(.., at_top)`, which can call `poolGrow`, which moves the unit tables up. So `r.hw = end_` went to the old table place, the block kept its old requested end, and the next realloc that moved it copied only the bytes up to that old end. Fix: `largeGrowInPlace` sets `hw` itself, after the grow. Test: `top_growth_then_move` in `hostlib/test/alloc_driver.zig` (`tests/alloc/alloc_test.mjs`), fails without the fix (code 1, content). wide1k without the probe patch: 1,000 places, law `ok 101`, 99,699 calls (as with the probe). e2e-web-1 and 2 (26/26 each), parity-web, boink-test, `scripts/desktop.sh test`, dvui-test-engine pass. Release wasm, 78 apps: the 40 Boink apps +14 B, Joy and calculator +6 to +15 B. Desktop and DVUI do not compile `alloc.zig` (they use only `hostlib/engine`), so they are not affected | H0; now (no held file) |
| H0b | Host code that does a `u128` multiply (for example `std.StringHashMap`) makes the wasm app import `__multi3`; runtime.js does not supply it, so the app does not load (H0 finding 2). Make the web host build supply it (compiler-rt) or fail at build time | `platforms/web/host/build`, `build.zig` | A build check; web **Done** (2026-11-25, `7bd2e80`, boink session): the web host objects set `bundle_compiler_rt = true` (`build.zig:116`), so no app imports `__multi3`; `scripts/e2e-web.sh` checks that every app imports only names runtime.js gives (2 mutants caught); boink apps 0 or -1 B (layout), others identical | After A10 (web host held) |
| H0c | wide10k (10,000 places) does not build: the Roc compiler ran 1,500 s and reached 10.4 GB (H0). Record as a compiler-scale finding; H3 measures with models and the 1,000 shapes until a smaller form exists | notes | - | - |
| H1 [E] | Design in section 12. H-lite (5.1): uncapped write table, write sets as `u32` set ids in the `u64` ABI, root fields kept first, nearest kept prefix, bit 63 only for overlapping overflow paths | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig`; `platforms/web/host/host.zig` (set id) | Calls on every example identical; synthetic calls recorded per shape; unit tests: a write past 63 paths is not all, a late read path gets its prefix bit; sizes at most +300 B; allocs; web; desktop; DVUI. **Done** (2026-11-26): H1 as 12.1, the write half of H-lite only (H1b, the root fields first and the nearest kept prefix, not built: H3 replaces the global read bits). Every path is kept once with no cap (`PTEXT`, `WIDS`, `ACC` in `compile.zig`); a write set is a set id in the `u64` (0, `ALL`, id + 1); `writeSet`, `joinSets`, `setIds`; no write is all because of a table limit; a dev swap keeps the paths and sets (a pending reply keeps its id). 4 unit tests, 4 mutants killed. H0 (clean worktree, check host): wide1k 93,940 and deep1k 94,041 calls, as 12.8, every one of the 100 writes equal to the H1 model; law `ok 101`; 1,011 holes at load. Example calls unchanged (l3-sets, e2e, DVUI, desktop); allocs within the committed limits. Size: +446 to +454 B per web app (+482 B speed), over the +300 B row (12.7 was an estimate) and under every budget; host.wasm +553 B: `node` +199 (mostly the second pass over an event's acts for its edit set: one set is made at a time), `newSet` +178, `nextPath` +60, `writeSet` +59, `pathAt` +44, `maskOf` +34, `pathSet` -21. H3 re-checks it | H0 |
| H2 | boink: past 64 paths in one file, a label scope with the exact paths around the op, in place of the fold to the root field or all (F2) | `zig/boink/src/gen.zig`, goldens | New golden with 70 paths in one file: no fold; `boink explain` shows the scopes; HTML goldens and examples byte-identical (no example has more than 30 paths) | H1 |
| H3 [E] | Design in section 12. Region bits (5.1), only when H1 leaves more than 5 % extra calls on a synthetic shape | `hostlib/engine/compile.zig`, `engine.zig`, `engine_dev_test.zig` | Synthetic calls: 0 extra per shape; example calls equal or lower; unit tests: 64 paths in one region, a late branch, `devSwap`, nested eaches with edit reports (the `EDITS` depth); sizes at most +800 B net of H1 per app; allocs; web; desktop; DVUI | H1, H2 |
| E1 | (boink session request, 2026-11-25) `Lift.each_window` computes its spacers in rows; `Html.window_rows` converts them to px, so a host such as macOS gets the row start, not a px string. Places: `packages/core/Lift.roc` gap_px 344-348, top 357, fillers 361, bottom 362-369 (line numbers of a973ffd) | `packages/core/Lift.roc`, `packages/html/Html.roc` | Web and desktop output byte-identical; e2e; desktop | After H3 (or before T13, the macOS adapter, if that comes first) |
| SP0 | `.scm` parser in Roc (`packages/spec`: Scm, Step, Emit) and `tests/spec/emit.roc` (docs/BOINK_SPECS.md) | `packages/spec/`, `tests/spec/` | Parser tests; 10 bad specs give their errors; emitted lines round-trip. Done: 56 tests (18 bad specs, 10 bad lines, round trip of `packages/spec/specs/every.scm`, 74 steps); `emit.roc` lives in `tests/spec/` because `tools/` is the ignored toolchain. Gaps for SP3/SP4: `\r` in the Rust and Zig tokenizers, the Zig token cap, the desktop/DVUI verbs and AT-SPI checks not in the design, the CSS-locator vocabulary rule | - |
| SP1 [C] | Native runner on TestHost: `TestHost.dom`, roles and names, input state, stubs, virtual time; `examples/counter/specs/counter.scm` | `packages/core/TestHost.roc`, `packages/spec/` | Counter spec passes; a mutant fails it. **Done** (2026-11-26): `TestHost.dom` (`Node` tree, element identities kept while mounted) and `TestHost.dispatch` (web bubbling); `packages/spec/Dom.roc` (roles, names, visibility, locators, a CSS subset), `Native.roc` (`Native.check`; verdict lines, BOINK_SPECS 3.4); 6 runner tests; `examples/counter.roc` runs `examples/counter/specs/counter.scm` in an `expect` (`roc test examples/counter.roc`, 11 steps pass); the mutant without `+1` fails with `fail 4 expect-writes 1 # 9:5: got 0`; core, unit, unit/dvui, emit tests pass; sizes equal the record (counter.wasm byte-identical). Found: a `Ctx` handler or task cannot run natively (no mutable cell), so stubs are staged only and `run-effect`, `answer-port`, `expect-port-sent`, `expect-document-title`, `expect-blocks`, `dev-save`, `dev-error` are refused for `native` (BOINK_SPECS 5). Open: add `roc test examples/counter.roc` to `zig build test` (build.zig not in SP1's files) | SP0 |
| SP1b | (SP1 findings, 2026-11-26) (a) `roc test examples/counter.roc` (the counter spec) joins the `test` step in `build.zig`; (b) design: a pure test `Ctx` that records sends (requests, port sends, URL pushes, task starts) so a native spec can step through a Ctx handler, `stub-http` answers and task nodes run (today `Ctx`/`Io` return `{}` and the native runner refuses these steps, BOINK_SPECS 5). A design subagent writes (b) as a BOINK_SPECS section with the core change it needs, before SP4 | `build.zig`; design: docs/BOINK_SPECS.md | (a) the test step runs the spec and fails on the counter mutant; (b) a design with sizes (release output must not change). **Done** (2026-11-26): (a) `build.zig` runs `roc test examples/counter.roc` in `test`: 121/121 steps pass; with the mutant (no `+1`, in a worktree) the step fails (`fail 4 expect-writes 1 # 9:5: got 0`, 119/121). (b) docs/BOINK_SPECS.md 16: a pure `Ctx` cannot exist (a `Ctx` handler is `=>`, and `roc test` refuses an effect in an `expect`, checked), so the design is a recording `Ctx` (`TestHost.recorder`, `Sent`, `dispatch_with!`, `reply`; `Ctx`/`Io`/`Await` unchanged) run by an effectful `Native.run!` on a test-only platform `platforms/spec/` (cell host, about 80 lines of Zig) that an app is built against with `roc build --replace-dep`. Prototype in `.tmp/wt-sp1b-proto`: a `Ctx` handler ran natively, its GET, port send, URL push and `Io` task were recorded and answered, law holds; sizes equal the record (0 B). Next rows SP1c, SP1d in BOINK_SPECS 16.9 | SP1 |
| SP1c | Core `TestHost.Sent`, `recorder`, `dispatch_with!`, `reply`; `platforms/spec/` (cell host, `Task`, `WebSocket`); `Native.run!` with the effect layer (docs/BOINK_SPECS.md 16); `zig build spec-native`, then in `test` | `packages/core/TestHost.roc`, `packages/spec/`, `platforms/spec/`, `build.zig` | `examples/fetch.roc` spec (stub-http, run-effect, expect-pending-effects) and a ports spec (emit-port, expect-port-sent) pass natively; a mutant reply (drops the body) fails; sizes equal. **Done** (2026-11-26): `platforms/spec/` (cell host, `Task`, `WebSocket`, `run.sh`), `TestHost.Sent`, `recorder`, `reply`, `Block` (Q5: the env at reply time) and `dispatch_given` in place of `dispatch_with!` (the steps stay pure and `Native.run!` replays a step past each Ctx handler, BOINK_SPECS 16.11), `Native.run!` with the effect layer (requests, `run-effect`, `expect-pending-effects`, timers on `advance`, the port outbox, URL changes, `emit-port`, tasks run after the step). `zig build spec-native` is in `test`: fetch (29 steps), ports (11) and counter (11) pass natively; the mutant reply without its body fails fetch; release sizes equal; Q1 to Q5 answered with the defaults (BOINK_SPECS 16.10) | SP1 |
| SP1d | Task nodes and `ctx.run!` tasks natively (16.5), timers on `advance` | `packages/spec/` | `examples/tasks.roc` and `examples/debounce.roc` specs pass natively; verdict lines equal SP2's on the same specs | SP1c, SP2 |
| SP2 | Web runner on `roc-playwright` (`tests/spec/web.roc`), `Missing.roc`, manual timer mode | `tests/spec/`, `platforms/web/www/runtime.js` | Verdict lines equal SP1's Owner: the boink session (agreed 2026-11-26) Done 2026-11-26 (`c536ab8`, the boink session): web verdict lines byte-equal to native on counter.scm (11/11), tests/spec/specs/locators.scm (16/16) and steps.scm (18/18); `zig build spec-web` (ci step spec-web); mutant killed; runtime.js +1,550 B raw / +459 B Brotli for the test clock (check host and `?manual-time` only), 1,320 B raw left under the runtime.js budget. Missing roc-playwright calls are stopgaps in tests/spec/Missing.roc; the list went to 06 for the user | SP1, M1|
| SP2b | (SP2 findings, 2026-11-26) (a) The native runner prints verdict lines only on failure (through `dbg`), so the SP2 gate runs a patched copy: give each spec a stable `.verdict` golden that both runners diff; (b) `Step.refusal` has no web cases: the web runner refuses HTTP stubs, ports, `expect-allocs`, `expect-tasks` and dev mode itself; move those into `Step.refusal` with the same error line | `packages/spec/`, `tests/spec/`, build steps | Both runners diff the same `.verdict` files; refusals come from one place; a mutant fails each. **Done** (2026-11-26): a golden `DIR/NAME.verdict` beside each spec (counter, locators, steps, fetch, ports), lines cut at ` # `, diffed by `scripts/spec-verdict.sh`; a runner that refuses a spec has its own `NAME.HOST.verdict` (its `test` and `error` lines) only while it refuses (`fetch.web.verdict`, `ports.web.verdict`); `BLESS=1` writes them (BOINK_SPECS 3.4). `spec-native` runs all 5 specs (tests/spec/spec_page.roc now on the spec platform too) against the goldens; `spec-web` diffs the web lines with the same files (no patched native copy). `Step.refusal` has the web cases and `for_host`/`for_runner` apply it to the runner's own `only` blocks too; `tests/spec/web.roc` lost its own list. Mutants killed: a changed golden line (both gates), `Step.refusal` without its web HTTP line (spec-web, fetch) | SP1c, SP2 |
| SP2c (done, BOINK_SPECS 6.1) | (06, 2026-11-26) Test-only code costs release builds nothing: move SP2's test clock (+1,550 B raw, +459 B Brotli in the shipped runtime.js) out of release, for example a separate script the check host injects. Owner: the boink session | `platforms/web/www/`, the check host, `tests/spec/` | runtime.js raw and Brotli back to their pre-SP2 sizes; spec-web byte-equal on the 3 specs; sizes record updated | SP2 |
| SP3 (done, BOINK_SPECS 6.2) | Desktop and DVUI drivers read canonical step lines | `uiscript.rs`, `script.rs`, `platforms/dvui/host/script.zig`, `scripts/desktop.sh`, `build.zig` | Counter spec equal on all four runners. **Done** (2026-11-27): the parser stays the Roc one; `Emit.driver` gives each driver its input (the `for_host` lines with only the runner's app, each step with its ` # L:C`; or the verdict lines when the runner runs nothing), `tests/spec/emit.roc --driver` writes it. The desktop driver (`platforms/desktop/host/src/specsteps.rs`, in `uiscript`: the headless Blitz harness; role locators from Blitz's AccessKit tree) and the DVUI driver (`platforms/dvui/host/specsteps.zig`, on `script.zig`'s engine-only `Run`; roles from the node kinds as DVUI gives AccessKit, css through DVUI's selector engine with the HTML type aliases) read the lines with their own tokenizers, one verb per step, and print the 3.4 verdict lines. A spec names one app per view vocabulary (`examples/counter/dvui.roc` for DVUI); `Step.desktop_runs`/`dvui_runs` list what each driver reads and `Step.refusal` refuses the rest with one wording (goldens `NAME.desktop.verdict`, `NAME.dvui.verdict`). Test-only, 0 B in release: cargo feature `spec` (`scripts/desktop.sh spec-host`, `targets/spec/`) and the DVUI root `main_spec.zig`. Gates `zig build spec-desktop`, `spec-dvui` (`scripts/spec-driver.sh`; ci steps spec-desktop, spec-dvui): counter.scm 11/11 on both (byte-equal to counter.verdict), new `tests/spec/specs/fields.scm` 21/21 on native, web, desktop, new `tests/dvui/specs/spec_controls.scm` 18/18 on DVUI; mutant (the counter without +1) killed on both drivers. Open (SP4): effects, the other core steps and host steps with a locator on both drivers (BOINK_SPECS 6.2 "Not yet"), the DVUI walk | SP0 |
| SP3b (done, BOINK_SPECS 6.3) | (SP3 open items, 2026-11-27; BOINK_SPECS 6.2) The desktop and DVUI spec drivers refuse effects and `advance`, host steps with a locator, and the setup items seed, initial-location and file; the shared tokenizers do not decode `\r`. Add each step the `.txt` suites use, so SP4's converter has a target for every line | `platforms/desktop/host/src/specsteps.rs`, `platforms/dvui/host/specsteps.zig`, `packages/spec/` | Each new step in a spec on desktop and DVUI (verdicts equal native's where it runs); a mutant per driver; old suites pass. **Done** (2026-11-28): `(host VERB ARG...)` carries a line of the host's own script vocabulary in an `only` block (the drivers run it with their old verb tables; `Step.host_typed` refuses a verb that has a spec step and names it); setup `seed N` (the old `sim N`) and `file`; `(host real)` first starts the real task layer on both; desktop adds advance, until, expect-tasks, expect-document-title, wheel, drag, expect-rect, bench wheel; DVUI adds advance, wait, until, expect-tasks, press Enter; `\r` decoded in the spec hosts only; navigation and ports refused for good (no meaning on these platforms); held requests (run-effect) still refused (no `.txt` line uses them). The map of every old verb to its step is BOINK_SPECS 6.3. New specs: timers (all four runners, equal lines), tasks and real (desktop and DVUI), pointer (desktop); a second mutant per driver (a 5 s timer) | SP3 |
| MC1 | (user decision 2026-11-28, from the macOS handover 6073cae) `boink_engine.h` names slot kinds 16 and 17 (`BOINK_SLOT_DERIVE`, `BOINK_SLOT_AWAIT`), beside kinds 0, 1, 2, 4, 5 and 6, so a non-Zig host hard-codes no number | `platforms/macos/engine/boink_engine.h`, `adapter.zig` | the header names equal `hostlib/engine/compile.zig` `DERIVE` and `AWAIT` (a test); `macos-engine`, `macos-upstream`. **Done** (2026-11-28) | - |
| MC2 | (user decision 2026-11-28) Remove the leftover `hint_quiet` from the macOS adapter and the `macos-ops` experiment (the engine reads none since C4c) | `platforms/macos/engine/adapter.zig`, `experiments/boink-targets/macos-ops/ops_test.zig` | no `H.hint_quiet` in `hostlib/engine`; `macos-engine`, the experiment test. **Done** (2026-11-28) | C4c |
| MC3 | (MC finding, 2026-11-28) The experiment `experiments/boink-targets/macos-ops` test 3 ("T4w window, 100 rows") panics `each_window: a spacer is not a row`, on 6073cae too (`.tmp/mac1/ops-base.out`). Fix the experiment or retire it (it predates the macOS adapter `platforms/macos/engine`). Low priority | `experiments/boink-targets/macos-ops/` | The test passes, or the experiment is removed with a note | - |
| SP3c (done for (a), BOINK_SPECS 6.4; (b) designed, 6.5) | (SP3b open items, 2026-11-28; BOINK_SPECS 6.3 "Open") What SP4's converter still lacks a target for: (a) a spec driver on the DVUI walk (`dvui STEP` lines, the DVUI-only verbs of `script.zig`, the window suites); (b) typed parity checks (`expect css`, animating and the other parity-only checks) so the tests/parity scripts run as specs on web | `platforms/dvui/host/`, `packages/spec/`, `scripts/spec-web.sh` | Each new step in a spec; a mutant per driver; old suites pass. **(a) Done** (2026-11-28): a fifth runner `dvui-walk`, the DVUI spec driver on the walk host (`main_walk_spec.zig`, DVUI's testing backend; `zig build spec-dvui-walk -Ddvui`, ci step `spec-dvui-walk`): actions through DVUI's widgets (`script.Dv.spec`, sharing the script verbs' code), `focus`, `pointer-move`, `expect-focused`, `expect-visible`, every `press` key, `scheme`; host lines run the walk's verbs (the window verbs of widgets 3 too; the real SDL3 window loop of dvui-test-window stays outside); `dvui STEP` is `(only dvui-walk ...)` (`host dvui`, `host hover` errors naming the step). New spec `tests/dvui/specs/walk.scm`; counter, timers, spec_controls, tasks, real pass on the walk; three mutants killed on it. **(b) not built**: about two days (the parity clock moved into the web runner, roc-playwright gaps for viewport and media, seven typed steps on web and desktop); design in BOINK_SPECS 6.5, row SP3e | SP3b |
| SP3e (done, BOINK_SPECS 6.5) | (SP3c (b), 2026-11-28) Typed parity checks per BOINK_SPECS 6.5: `expect-css`, `-animating`, `-animations`, `-keyframes`, `-frames`, `-scroll` (core), `expect-entry` (web), `size`/`motion`/`scheme`/`expect-rect`/`wheel` on the web runner; the parity virtual clock as a test-only page script | `tests/spec/web.roc`, `tests/spec/Missing.roc`, `platforms/web/www/`, `packages/spec/`, `platforms/desktop/host/src/specsteps.rs` | A parity script as a spec, equal verdicts on web and desktop; a mutant per runner. **Done** (2026-11-28): seven typed core steps (`expect-entry` is core too: the desktop harness has it, the design was wrong there); `size`, `scheme`, `motion`, `wheel`, `expect-rect` became core steps (native refuses the rendered steps, DVUI the CSS checks, each with a named reason; `host_typed` names the typed step for the old host lines). The parity clock of `parity.mjs` is folded into the test-only `platforms/web/www/test-clock.js` (one `advance` for intervals, animations and frames; `sync`/`settle` after each action; `follow` for `until`): 0 B in `runtime.js` and the release pages. The web runner opens `?manual-time&bare` (`serve.mjs`: the shared page without its style, as the desktop window); roc-playwright 0.15.1 lacks `setViewportSize`, `emulateMedia` and `mouse.wheel`, so `Missing.call!` writes those Playwright protocol calls on the page's driver pipe (own id, answer unread) and waits in the page for their effect (request for roc-playwright: these three Page calls). A CSS locator in a typed check is found by page JavaScript (`Missing.on_css!`), since `Missing.on!`'s element numbers broke the render law while animation events updated the app. Desktop: the harness checks of the same meaning on a spec locator. Six parity scripts ported line for line as `tests/parity/specs/*.scm` (frame_tween, builtin_always, builtin_once, flip_remove, anim_clock, anim_timing), the same `.verdict` lines on web and desktop, DVUI refusals goldened. Mutants: five app mutants (`scripts/spec-parity-mutants.txt`) killed at `expect-css`, `-rect`, `-keyframes`, `-scroll`, `-entry` on both runners; on the web also the clock without its seek, frame count and pending frames, and `Missing.call!` sending nothing. `parity.mjs`/`parity-web` unchanged (SP4 removes them); `resub` stays a `parity.mjs` step | SP3c |
| SP3d | (SP3b open items, 2026-11-28) A held request on the task layers (`run-effect`, `expect-pending-effects`, the HTTP stubs) via a park-and-wake wait in tasks.rs and tasks.zig; dev mode on the spec host. No `.txt` line needs them (SP4 does not wait on this row) | `platforms/desktop/host/src/tasks.rs`, `platforms/dvui/host/` tasks, spec drivers | A spec holds then releases a request on desktop and DVUI; mutant killed | SP3b |
| MC4 | (user decision 2026-11-28, from the macOS adapter: `\|global` rows of a windowed each emitted INTRO and LEAVE on a scroll, 8 and 6 records in a probe) In a windowed each, the rows a scroll mounts or unmounts emit no animation records; a row inserted into or removed from the model inside the window keeps them. Owner of the engine hunk: roc-shpadoinkle-4f (review before landing) | `hostlib/engine/compile.zig`, `engine.zig`, `packages/core/Lift.roc`, `Attr.roc`, `zig/boink/src/gen.zig` | A host-neutral engine test; a mutant without the fix fails; ANIMATION_DESIGN 4.7. **Done** (2026-11-28): mode bit 16, a window move (`n` 2 on the handler op, `compile.WINDOW_N`; `Handler.window` when every act of the event has it). `Lift.window_scroll` and the pin handlers of `Lift.each_window` have mode 20 (4 + 16); boink's window handlers too (`HRef.window`). `runActs` sets `WINDOW_MOVE` for the refresh of a window move, and `introOf`, `removeIn` and `flipFirst` emit nothing then. Test `hostlib/engine/engine_window_test.zig` (in `dvui-test-engine`). Goldens: the window handlers of `tests/boink/window*` and `target_macos_window` (mode 20, op `n` 2) | 4.7 |
| MC4b | (MC4 review, 2026-11-28) A model insert or removal inside a windowed each can push a row across the window bound; that row still plays its outro (or intro), though it stays in the list. Rule to build: a row that leaves or enters only through the window bound plays nothing, whatever the event (by key membership in the whole list, not the handler). Low priority; ANIMATION_DESIGN 4.7 names the limit | `hostlib/engine/engine.zig`, `compile.zig` | engine_window_test case: an insert at the top of a full window gives no LEAVE for the pushed-out row; mutant killed; sizes | MC4 |
| SW1 | (AW9.3 finding F3, 2026-11-28) On DVUI, `rows = rows.swap(0, 1)` in a click handler fails the engine check: "broken promise: read set: after the click handler, whose write set the template states, a key of an each changed from 1 to 2" (a shape edit, mode 4). Found with item awaits; check whether it happens without them, then fix the read-set promise for a reorder (engine or DVUI host) | `hostlib/engine/`, `platforms/dvui/host/` | A DVUI template with a swap in a handler passes the check; an engine test; mutant killed; sizes | **Done** (2026-11-28). Cause: the DVUI platform's `say!` dropped kind 10, so the edit reports (`Ctx.edit!`) of a handler that names `=/rows` never reached the engine. The view lowering puts the stored mark around the each but writes no base report (`arm 1`), so `runActs` trusted "no report: the list did not change": no keys call, the items stayed (render law broken too). It happens without awaits. Not the check and not the engine: the platform now forwards kind 10 (`Host.edit!`, `roc_edit` in `hosted.zig`, `E.addEdit`), as web and desktop do. New `examples/dvui_tpl/swap` (`dvui-tpl`): swap, swap out of range, append, prepend, drop_at on a plain list and a swap of a list with item awaits; a swap calls 0 holes. Mutant (`roc_edit` drops the report) fails at the first swap. No engine change, so no engine test. Docs: BOINK_WRITES 3.4 (every host forwards kind 10), BOINK_RUN_WRITES 3.4 and Q5, dvui/TEMPLATES (the SW1 limit row is gone). DVUI headless libhost.a +4,918 B (the engine's `addEdit` path is now linked; no budget); web sizes equal. Left for the boink session: the workarounds `flip` (`tests/boink/target_dvui_await_item`) and `rotate` (`examples/dvui_tpl/rows`) can go back to `rows.swap(0, 1)`; the `gen.zig` `armTokens` comment ("its host drops kind 10") is stale |
| SW1b | (SW1 follow-ups, 2026-11-28; boink session) (a) `tests/boink/target_dvui_await_item` `flip` and `examples/dvui_tpl/rows` `rotate` back to `rows.swap(0, 1)`; (b) the stale `gen.zig` `armTokens` comment "its host drops kind 10"; (c) optional: arm reports for the view lowering now that DVUI forwards kind 10 (calls and sizes measured) | `zig/boink/src/gen.zig`, the two apps | dvui-tpl, boink-test; (c) calls equal or fewer, sizes. Done (2026-11-28, BOINK_TASK_WRITES "SW1b and BG1 result"; base `76e10c4`): (a) `target_dvui_await_item` `flip` replaced by `rows = rows.swap(0, 1)` (golden made again; `items.txt` swap 11 to 0 calls); `examples/dvui_tpl/rows` keeps `rotate` (9 calls) and gets a new `#swap` button with 3 new steps (swap 0, bump 1, swap back 0); (b) the `armTokens` comment; (c) not built: `Template.lower` gives an `On` an empty `b`, so arm tokens need a core change, and the edit steps already call 0. Gates: boink-test 228/0, boink-lsp-test 0 failed, dvui-tpl 14 scripts, dvui-check, dvui-test-sched, e2e-templates-2 10/10, sizes equal | SW1 |
| GL1 | (M11 C0 review, 2026-11-28) 391e2e7 made only the desktop and macOS glue again with the acq_rel decrement; the web and DVUI glue still differ from `ZigGlue.roc` output. Make them again from the generator and add a `--check` for web and DVUI glue, as `scripts/desktop.sh glue --check` | web and DVUI `roc_platform_abi.zig`, scripts | Every platform glue equals the generator output (checked in ci); sizes (expected 0 B on single-threaded wasm). **Done** (2026-11-28): 391e2e7 was on the macos-ci branches only (master glue already equalled the generator); its ZigGlue.roc acq_rel/acquire change and the desktop and macOS glue come to master verbatim, web and DVUI glue made again (the same 7 lines each). New `scripts/glue.sh [--check] [desktop\|macos\|web\|dvui]` (one table, all five glue files; `desktop.sh glue` calls it) and ci step `glue`. Sizes: web 0 B; DVUI headless -88 B, desktop release -48 B | - |
| DP0 | (deployment recipes, 2026-11-28; ssr.md decision Q6) The web spec runner on a page served by an external server: a base URL for the run (not serve.mjs's `/NAME/`), no test clock required; steps on the raw HTTP response of a URL (status, a header's value, the body contains or lacks a string); a hydration step (`app.hydration.hydrated` and server-node identity through a check-flavor test hook, 0 B in release files); a spec marked web-only, which the native runner skips with one line | `tests/spec/web.roc`, `tests/spec/Missing.roc`, `packages/spec/` (Step, Emit), docs/BOINK_SPECS.md | spec-web unchanged on the existing specs; a new spec on `examples/hydrate` through serve.mjs as the external server passes; mutants: the header step ignores the value, the hydration step ignores node identity; native runner skips web-only specs; sizes equal . **Done** (2026-11-28; spec hunks reviewed by the desktop session): `web --base URL`, `(setup (page "/PATH"))` (no test clock; clock steps refused), `expect-status`, `expect-header`, `expect-body-has`, `expect-body-lacks` (basic-cli Http.send!, no redirect, 5 s), `expect-hydrated` (app.hydration and node identity with window.serverNodes), `(setup (hosts web))` with the one-line skip on other runners (spec-verdict accepts it with no golden); examples/hydrate/specs (hydrate 15/15 and 3 specs that fail on purpose for the mutants); BOINK_SPECS 6.6. spec-web split (desktop session condition): `spec-web` 52 s, new ci step `spec-web-mutants` 250 s (16 mutants). Gates on ad3ccfd + DP0: packages/spec 126/126, spec-web, spec-web-mutants, test (with spec-native) 230 s, spec-desktop 192 s, spec-dvui 212 s, spec-dvui-walk 235 s, sizes equal. Mutants killed: header value ignored, node identity ignored, lacks ignored. Missing.roc untouched | SP3e (done) |
| DP1 | (ssr.md 2, DP1, with review fixes B1, B2, S4, S5/S6, S7, S9, nits) `examples/ssr/`: `lib/` package (`Page.boink`; pure `init : Flags -> Model`; `Flags.roc` line codec; a percent-decoder for path and query, with expects), `client/app.roc` (web), `server/` on basic-webserver 0.22.0 (`Route`: flags from the request plus one server-side field that always holds `</script><!--`; encode, then model from that exact string, render, embed; flags element `<script type="application/json">` with `replace_each("<", "\\u003c")`; over 64 KiB of flags gives 500; `HOST`/`PORT`; strict CSP `script-src 'self' 'wasm-unsafe-eval'`; static `boot.js` per flavor, the test hook in the check one only), committed `lib/.gitignore`. `scripts/ssr.sh check` (boink gen, `roc check` and `roc test` of lib, client, server), `build [check\|release]` (one server binary for both flavors), `serve` | `examples/ssr/**`, `scripts/ssr.sh` | `ssr.sh check`; both flavors build; curl of 3 request-dependent URLs equals `prerender.mjs` of the same flag strings byte for byte; mutants: codec without the `%` escape, decoder off by one, no `\u003c` escape (killed by an expect on the Shell); sizes equal (no shipped file changes) . **Done** (2026-11-28): examples/ssr (lib: Page.boink, Flags line codec, Percent decoder; client with boot.js and the check-only boot-check.js hook; server on basic-webserver 0.22.0: Route, Shell with the \u003c escape, the 64 KiB cap as 500, CSP `script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'`, HOST, PORT, BOINK_WWW) and scripts/ssr.sh. Gates on 1f841c6: ssr.sh check (lib 197, client 200, server 213 tests), build check (app.wasm 117,506 B) and release (83,988 B), 3 request-dependent URLs equal prerender.mjs byte for byte, headless hydration on both flavors (same nodes on check, law 0 fails, 0 CSP violations, the onerror payload stays text), sizes equal; on 7eada6b (manager): ssr.sh check. Mutants killed: codec without %, decoder off by one, no \u003c escape, decoder without +. Findings: the 64 KiB cap is unreachable from a request (host caps the request head at 32 KiB), only expects cover it; no ci step runs ssr.sh check yet (DP2 adds it) | - |
| DP2 | (ssr.md DP2, review S1, S10 by Q6) `examples/ssr/specs/*.scm` (web-only): `/items/3` and `/items/5` give different models; the raw body has `\u003c` and no `</script><!--` in the flags element, and `&quot;` in an attribute that carries a `"`; hydrated with the same nodes, a click, the render law on check; the same on release (no law); the CSP header present and the page hydrates under it. `scripts/e2e-deploy.sh` (build, start the server, run the specs, stop the server with a timeout; skips with a warning when `.roc-version` is ahead of the basic-webserver pin); `zig build e2e-deploy`; ci step `e2e-deploy` in the default run | `examples/ssr/specs/`, `scripts/e2e-deploy.sh`, `build.zig` (one step), `scripts/ci.sh` (one line) | e2e-deploy passes on check and release; mutants: no `\u003c` escape, server drops the query, client ignores its flags, whitespace in `#app`, no `&quot;` (M5), inline boot script (CSP); the skip path tested once with a fake pin . **Done** (2026-11-28; the expect-adopted hunks reviewed by the desktop session): examples/ssr/specs (ssr_items, ssr_items5, ssr_escape, ssr_csp, ssr_hydrated_check, ssr_adopted_release), new runner step `(expect-adopted)` (app.hydration only, for release pages with no test hook), scripts/e2e-deploy.sh (an examples list; skips with a warning when .roc-version differs from the basic-webserver pin; runs ssr.sh check), zig step and default ci step e2e-deploy (34 s warm). Gates on d334797 + DP2: e2e-deploy (5 specs per flavor), zig build e2e-deploy, ci e2e-deploy, ci test 185 s, packages/spec 127, spec-web, the skip path with a faked pin, the 4 driver hosts skip, sizes equal. Mutants killed: no \u003c escape, server drops the query, client ignores its flags, whitespace in #app, no &quot; (only the raw-body step sees it: the client sets the attribute again), inline boot script (plus a control run without the CSP). Finding: a skipped e2e-deploy shows as pass in ci | DP0, DP1 |
| DP3 | (ssr.md DP3) `examples/spa/`: basic-webserver serves `index.html` (`check: false`), `runtime.js`, `boot.js` and the release `app.wasm`; a GET of a path with no extension gives `index.html` (deep link), a missing asset 404. `scripts/spa.sh`; `examples/spa/specs/*.scm` run by `e2e-deploy.sh` | `examples/spa/**`, `scripts/spa.sh`, `scripts/e2e-deploy.sh` | specs: MIME types (`application/wasm`, `text/javascript`), the release wasm served, a deep link mounts, a missing asset is 404; mutants: no fallback, the check wasm staged, fallback for every path . **Done** (2026-11-28): examples/spa (a plain-Roc client whose flags are location.pathname; index.html with an empty #app and boot.js, no inline script, absolute URLs; a basic-webserver 0.22.0 server: the host serves runtime.js, boot.js, app.wasm with their MIME types, a path whose last segment has no dot gets index.html with 200 and the ssr CSP, other paths 404, other methods 405), scripts/spa.sh (release only), one `spa` line in e2e-deploy.sh; specs spa_page, spa_deep_link, spa_missing, spa_wasm_release (the release wasm lacks the check-only exports debug_on and debug_report). Gates on 842a20c: spa.sh check (client 164, server 7 tests), e2e-deploy (ssr check and release, spa release), ci e2e-deploy 41 s, sizes equal; spa app.wasm 74,760 B. Mutants killed: no deep-link fallback, check wasm staged, fallback for every path. Finding: e2e-deploy.sh run directly in a fresh checkout fails at ssr.sh check (no zig-out/bin/boink: check runs before build, which runs zig build host boink); the zig and ci steps are not affected (row DP2b) | DP0, DP1 (shares the e2e-deploy script) |
| DP2b | (DP3 finding, 2026-11-28) `scripts/e2e-deploy.sh` run directly in a fresh checkout fails at `ssr.sh check` with "no zig-out/bin/boink": it runs each example's `check` before its `build`, and only `build` runs `zig build host boink`. Build the boink tool (and host) once before the checks | `scripts/e2e-deploy.sh` | e2e-deploy.sh passes in a fresh worktree with no zig-out; the zig and ci steps unchanged . **Done** (2026-11-29): e2e-deploy.sh runs `zig build host boink` once before the examples loop (log in .tmp/e2e-deploy/zig.build). Gates on f3951b8: a fresh worktree with no zig-out passes, the normal worktree passes, ci e2e-deploy 44 s | DP3 |
| DP5 | (ssr.md DP5, review; decision Q4) `{#await}` and task nodes in a hydrated page: the server renders `pending`, the browser starts the task after hydration. Probe, then a spec in `examples/ssr` (a task node in `Page.boink`): adopted, the task runs once (not once for the adoption and again for a mount), its settle shows. A failure becomes a new `runtime.js` row | `examples/ssr/lib`, `examples/ssr/specs` | the spec on check and release; mutant: a second start after adoption is caught . **Done** (2026-11-29): works with no runtime.js change. examples/ssr: an `{#await}` on /greet (task greet! GETs /api/greet on the same server; Percent.encode), the server route sleeps 500 ms and counts greetings per name in SQLite (GREETS_DB; `:memory:` is refused by basic-webserver), a name over 40 bytes gives 400; specs ssr_await_check (17 steps), ssr_await_release (6), ssr_await_catch (5, both flavors). The server renders the pending part; the page is adopted; the task starts once after hydration (counted on the server: the page's start plus the spec's own GET read "(greeting 2)"); the settle shows; the law holds after it; a write to a field the task does not read starts nothing. Gates on f3951b8: e2e-deploy (ssr both flavors, spa), ssr.sh check (lib 204, client 207, server 220), sizes equal. Mutants killed: a second app booted (only the server count sees it), the server renders the settled part (not adopted). Finding: row TC1 (a pending task holds the whole model); the example limits the await to /greet and its check spec clicks only after the settle | DP2 |
| TC1 | (DP5 finding, 2026-11-29) A pending `{#await}` task holds the whole model. On the check host any write while the task waits fails the render law: `broken promise: model capture: a reply (task) of the "init" handler holds a part of the model at depth 1 (path +8; refcount 2, 1 in the model)` (+8 is `items`; +20 `motd` without items), though the task reads only `name` (generated `boink_task_0 = \|m, _env, _d\| { name = m.name; \|io\| greet!(name, io) }`). Likely Roc closure lowering capturing `m`, or the start path in `boink_start`/`boink_aw` (gen.zig) keeping the model alive; not confirmed. Cost: the next write to a held heap field copies it. Not SSR-specific; search_tpl misses it (only small strings). Repro: `.tmp/dp5/repro_capture_check.scm` (click `#inc` on `/greet?name=Pa` while pending, then the law) in examples/ssr/specs, `e2e-deploy.sh check`. Find the cause (a minimal repro outside SSR first), fix, and turn the repro into a spec; then drop the `{#if path == "/greet"}` limit and the click-after-settle note in examples/ssr . **Done** (2026-11-29): the cause was the start of an await, not the task. The settle closure of `boink_aw` (gen.zig) read `boink_c.block`, so it captured the whole call record with the model box (core `Template.await_box` the same, with `c.block`); the pending task held the box, and the next write copied each refcounted part. Fix: both bind the block first (`boink_b = boink_c.block`; core `block = c.block`, core patch). Tests: examples/ssr spec ssr_await_write_check (a click while the task waits on `/greet`, the law), search_tpl and plain_await_tpl get a `note` made at run time (a literal is static: the check skips it) and a write while a task waits. Mutants killed: gen.zig reverted (the SSR spec, search_tpl LawB, plain_await_tpl), core reverted (plain_await_tpl LawPendingWrite). Four await goldens get one line. docs/BOINK_TASK_WRITES.md "TC1 result". Finding, row TC2: a task that binds a refcounted name (a name from the query) still holds it by design, and the check host reports that; the `/greet` limit stays until TC2 | `zig/boink/src/gen.zig` or a Roc compiler report; `examples/ssr` | the repro passes; the law on a write while a task waits, on web and DVUI; boink-test, boink-lsp-test, e2e-templates, dvui-tpl; sizes | DP5 |
| DP5b | (TC1 follow-up, 2026-11-29) examples/ssr: drop the `{#if path == "/greet"}` limit on the await and the after-settle-only clicks in `ssr_await_check` (and its header note), now that a pending task holds no model part; keep a spec that writes while the task waits | `examples/ssr/lib/Page.boink`, `examples/ssr/specs/` | e2e-deploy (both flavors), ssr.sh check, sizes | TC1, TC2 |
| TC2 | (TC1 finding, 2026-11-29) A task binds the names it reads at its start (D3, AW9.2). When such a name is a heap string or list, the pending task holds that part of the model, and the check host reports `model capture: a reply (task) ... holds a part of the model` on the next write while the task waits (examples/ssr on `/greet?name=AwaitWrite`: `name` at +32). This is the design, not a capture of the model. Decide: the check skips the parts that a task's own bindings hold (host), or the promise names this case, or the task copies what it binds (an allocation per start). Then drop the `{#if path == "/greet"}` limit in examples/ssr and add a named page to ssr_await_write_check | `platforms/web/host/host.zig` (`dbgDeep`), or the design (BOINK_TASK_WRITES D3) | a write while a task with a heap-string binding waits keeps the law; sizes | TC1 |
| DP4 | (ssr.md appendix A, review B1, S2, S3, S7, S8, N1; decisions Q3, Q5) `docs/RECIPES.md`: the deployment options the layers give (SPA on web, served SPA, SSR with hydration, the Joy reference, DVUI, Blitz desktop, macOS, specs and TestHost; the build-time prerender only as the hydration test harness). User docs: every option described as ready, no branch or step status. Hosting notes (HOST/PORT, static musl binary in a scratch image, TLS at a reverse proxy, SIGTERM drain), CSP, the flags rules (escape as code, JSON only when the app already has a JSON decoder), the `{#await}` result of DP5. README line; the stale line reference in BOINK_SIGNALS.md:185; CHANGELOG entry | `docs/RECIPES.md`, `README.md` (one line), `docs/BOINK_SIGNALS.md`, `CHANGELOG.md` | every command in RECIPES run once; links resolve . **Done** (2026-11-29): docs/RECIPES.md (layers; a table of options; SPA on web, served SPA, SSR with hydration with the flags rules, XSS, CSP and {#await}, the prerender as the hydration test, Blitz, DVUI, macOS, Joy, TestHost and specs; hosting; outside this repo), the README line after the layer table, stale line references in BOINK_SIGNALS (185 hydrateFrom and nearby), CHANGELOG entry. Gates on 51efb1b (patch rebuilt on 5a4dd15): every command in RECIPES run once (37 results; builds and tests exit 0, servers stopped by timeout; e2e-deploy 18 specs), 23 links, 0 bad. Corrections against the design draft listed in .tmp/dp4 (agent report): web-apps not apps, spa.sh and ssr.sh commands as built, the 500 cap, no release flavor keeps a static render, JS module MIME type is the hard requirement (runtime.js compiles the wasm bytes), no --replace-dep outside the repo | DP2, DP3, DP5 |
| SP4a (done, BOINK_SPECS 6.7) | (SP4 split, 2026-11-28) tests/parity (57 `.txt` scripts, run by `parity.mjs` through ci step parity-web on the web and by the desktop harness in desktop-test-2's `ui`) as `.scm` specs in `tests/parity/specs/` with the converter `scripts/spec-from-txt.py` (BOINK_SPECS 6.3 map; never drops a line); `resub` a web host line; then remove `parity.mjs`, `scripts/parity-web.sh`, the ci step parity-web, the `.txt`/`.expected` files, the `parity/` entries of `scripts/desktop.sh`'s `UI` and the `*_desktop.roc` copies the harness alone used | `tests/parity/`, `scripts/spec-from-txt.py`, `packages/spec/Step.roc`, `tests/spec/web.roc`, `platforms/web/www/` (test-only), `scripts/ci.sh`, `scripts/desktop.sh` | Same pass set (every script passed on both: web 57, desktop 56; each spec passes on the runners that ran its script); calls equal (the `expect calls` lines are spec steps); spec-web and spec-desktop each well under 600 s (split as CI2 did if one nears it); sizes equal. **Done** (2026-11-29): 59 specs (51 converted, the 6 of SP3e, `todos_flip_tpl`, and `media_renew` split into `media_renew` on both runners and `media_resub` on the web for its web host line `(host resub)`, `platforms/web/www/test-resub.js`); every spec names `(hosts ...)`, so the DVUI drivers skip them (the 12 SP3e DVUI refusal goldens gone). Pass set equal: web 58 script runs passed on d334797 (parity-web 55 s), 59 specs pass on spec-web; desktop 56 passed (desktop-test-2 `ui`), 56 specs pass on spec-desktop. Time: spec-web 52 to 98 s, spec-desktop 192 to 189 s, desktop-test-2's `ui` 116 to 60 scripts (146 s), parity-web's 55 s gone. Findings: `bare` now also drops an app page's own stylesheets (examples/todomvc's style.css moved the rows, unlike parity.mjs's style-less page); spec-web gave a spec that does not parse an empty golden under BLESS (now a failure); `(press focused ...)` in BOINK_SPECS 6.3 was the emitted line, the form is `(press "K")`; spec-web needs `zig build boink` (the template TodoMVC) | SP3e |
| SP4b (done, BOINK_SPECS 6.8) | tests/dvui (61 `.txt`: scripts 23, sched 15, real 7, window 10, boinktest 6; build.zig's dvui-test-* steps) with the same converter (a `dvui` mode: `dvui STEP` is `(only dvui-walk ...)`, the script driver's own verbs `(host ...)` lines in `(only dvui dvui-walk ...)`). The sched goldens (`tests/dvui/sched/*.expected`, compared by run.sh over seeds 1 to 20, and by the desktop's sched suite) are task logs, not verdict lines: they stay as data a host check names, or the sched suite stays a `.txt` suite and the row says so. The window suites need the SDL3 window host (6.4): they stay unless a window spec runner exists | `tests/dvui/`, `build.zig`, `scripts/spec-from-txt.py`, `platforms/dvui/host/` | Same pass set as dvui-test-engine, -sched, -real, -walk; calls equal; time at most +10 %. **Done** (2026-11-29): converter mode `dvui` (`scripts/spec-from-txt.py`); 30 scripts are specs: tests/dvui/scripts (23; `counter` as `counter_dvui.scm`, the name of examples/counter's spec, and the gate now refuses two specs of one file name), `(hosts dvui dvui-walk)` for the 8 both drivers ran, `(hosts dvui-walk)` for 15, run by spec-dvui and spec-dvui-walk; tests/dvui/real (7), `(hosts dvui)`, run by dvui-test-real's run.sh on the spec host between its server checks. The DVUI spec gates build and run every spec at `--opt speed` and `dev`, the walk with the old walk's variants (`VARIANTS`: `BOINK_LAYOUT=dvui` for every spec, `BOINK_SCALE=2` for layout and windows, todos-look on todos_css.roc and with `BOINK_CSS_FULL=1`). Driver: host-line files are paths from the repo root; a real run's end checks IO threads and fds (`exitIoCheck`) and a `checks` with no step after it; on the walk the plays' clock is held across a step that is not `advance`, `until` or a host line (without it tween, tween_flip and tween-walk failed at their first `expect tween`). Same pass set: engine 16 runs (8 scripts x 2 opts) to 16 spec runs; walk 102 runs to 102 spec runs; real 9 script runs to 9 spec runs (abort counts 3, 1, 1 and both Close-code lists equal); `tween_flip` has an engine golden `tween_flip.dvui.verdict` (its walk-only checks). Calls equal: 22 `expect calls` lines, the same values per script, are 22 `expect-calls` steps, all passing. Time (base d0fe80d against the change, same machine, other agents' jobs between): engine 86 to 44 s, spec-dvui 53 to 43 s, real 111 to 81 s, walk 182 to 94 s, spec-dvui-walk 94 to 211 s: 526 to 473 s; sched 102 to 109 s (unchanged). Hand edits: lists.scm (`expect count task 5`: task nodes are no locator elements; the next `expect-tasks` checks the five), real/search.scm (`label :nth 0`). Stay `.txt`, with reasons (BOINK_SPECS 6.8): tests/dvui/sched (15, task-trace goldens over seeds 0 to 20 that tests/desktop/sched compares with its own: row SP4e), tests/dvui/window (10, the SDL3 window loop), tests/dvui/boinktest (6, inputs of the `--boink-test` runner's own tests) | SP4a |
| SP4c | tests/desktop (114 `.txt`: the m0 to m7, queue, perf, dev, sets, real and sched suites of `scripts/desktop.sh`) with the converter (a `desktop` mode: harness-only verbs as `(only desktop (host ...))`); rect and pixel goldens stay as files the steps name (BOINK_SPECS 8); dev mode needs the dev host on the spec host (SP3b open) or those scripts stay | `tests/desktop/`, `scripts/desktop.sh`, `scripts/spec-from-txt.py` | Same pass set as desktop-test-1/2/3; calls equal; time at most +10 % | SP4a |
| SP4e | (SP4b, 2026-11-29) The sched suites of both hosts as specs: tests/dvui/sched (15) and tests/desktop/sched (15) are one script per app on two drivers, and tests/desktop/sched/run.sh compares the desktop's task traces with tests/dvui/sched/NAME.expected. One spec per app on the desktop and DVUI drivers, with the seed sweep (BOINK_SIM_SEED 0 to 20: verdict lines equal at every seed) in the gate and the seed-0 task trace as a golden the gate compares, shared by both hosts (the `.expected` files' trace lines; their per-step hole-call and op counts kept or given up on purpose) | `tests/dvui/sched/`, `tests/desktop/sched/`, `scripts/spec-driver.sh`, both spec drivers (the trace to standard error, as today) | Same pass set as dvui-test-sched and desktop-test-1's sched; the traces equal across hosts as today; time at most +10 % | SP4b, SP4c |
| RT1a | (RT1, user request 2026-11-29: one declarative reactivity-count system; design `.tmp/design/rt1.md`, decisions at its end) Engine counters under comptime DEBUG (totals per kind plus per-hole buckets named by hole kind and read set) and host exports (web check host, cargo `spec`, DVUI spec hosts); starts with the probe (own callable per hole; read-set id back to label text); delta and gauge kinds (`running`, `blocks` are gauges) | `hostlib/engine/`, hosts | Counters equal today's `expect calls` on the dvui_tpl scripts; sizes equal (0 B in release) | LC1, ED1 |
| RT1b | The `(expect-react "NAME" [:at-most KIND...] [:skip KIND...])` checkpoint on all five runners: law and debug check, then `react "NAME" KIND N` lines (a kind a runner cannot count: `refused KIND # reason`); verdict line `ok N expect-react "NAME"` only; a count mismatch does not end the run; window: since the start of the last action step | `packages/spec/`, the five runners | A spec per kind per runner; mutants | RT1a |
| RT1c | `scripts/react.sh` (check, update [--allow-worse], run --label, diff, compare, show) and the per-spec record `DIR/NAME.react` (TSV, one row per checkpoint and kind, one column per runner, a delta/gauge header); one line per changed cell; check fails on any change of an exact cell, decreases included; run inside the existing spec gates; rule: whoever changes a count runs `update` in the same commit. RT1d with it: inline expect-calls/expect-writes become aliases, then go | `scripts/`, spec gates, 4 specs | Mutants: a changed cell fails, at-most passes a drop, exact fails it; IX1 no-mark and AW12 13-vs-7 killed | RT1b |
| RT1e | dvui_tpl and tests/boink/target_dvui `.txt` scripts become specs with checkpoints (spec-from-txt.py); each count equals its old `expect calls` except multi-update steps, listed old and new in the commit | `examples/dvui_tpl/`, `tests/boink/target_dvui_*` | dvui-tpl coverage moved; same pass set | RT1c, SP4b |
| RT1f | The count steps of the 9 template e2e tests become spec checkpoints (boink session reviews; every changed count listed old and new; cumulative starts become per-step deltas) | `tests/e2e/*_tpl_test.roc`, specs | Same mutants killed | RT1c |
| RT1g | The 12 L3 e2e count tests, with SP5 | `tests/e2e` | as RT1f | RT1c, SP5 |
| RT1h | Docs: BOINK_SPECS section 17 (with each step) | docs | - | RT1b |
| SP4d | With the DVUI `.txt` script driver gone (SP4b), the spec driver is the DVUI test driver (SP4b note, 2026-11-29: `--script` stays for tests/dvui/sched until SP4e and for the window suites, and `script.zig` stays as the `--boink-test` runner of app authors; this row drops only the spec-driver gate of the test hosts): drop the comptime `@hasDecl(root, "spec_steps")` gate in `platforms/dvui/host/main.zig` (and the `\r` gate in `script.zig`) so the test hosts always enter `specsteps.zig`; the release hosts stay without it (0 B) | `platforms/dvui/host/` | spec-dvui, spec-dvui-walk; sizes equal | SP4b |
| SP5 | Migrate the web e2e tests to specs beside their apps (SP4a note, 2026-11-29: serve.mjs `bare` now strips an app page's own stylesheets; the e2e tests need a way to open an app page without `bare`) | `tests/e2e`, `examples/*/specs` | Same tests pass; e2e web at most 300 s; native under 60 s | SP2 |
| SP6 | Walks `--walk SEED STEPS` (native, desktop, DVUI) and a soak spec | runners, `scripts/ci.sh` | Seeds 0 to 9 x 200 steps under 120 s; planted engine fault found | SP4, SP5 |
| FZ1 [E] | Keyed plan and LIS against a model, seeded loop | `hostlib/engine/keyed_fuzz_test.zig` | 3 planted mutants killed; under 2 s. Done `b22477a`: 10 seeds, 20,000 plan and 10,000 `markStay` cases in about 1.3 s, 3 of 3 mutants killed, no engine bug found | - |
| FZ2 [E] | H3 read pages against a no-cache model | `hostlib/engine/compile_pages_test.zig` | 3 planted mutants killed; under 2 s | H3.1 |
| FZ3 | Keyed apply: TestHost against the DVUI engine-only driver | `tests/dvui/`, `packages/spec/` | 500 sequences equal; `reconcile` mutant killed | SP3, FZ1 |
| BM0 | Size record: `scripts/perf-record.sh sizes [--update]`, `perf/sizes.tsv` (web release wasm of the "sizes" apps, jsbench_tpl and todomvc_tpl at `--opt=size`, jsbench_tpl at `--opt=speed`, runtime.js raw and Brotli 11), with the conditions header (`docs/BOINK_BENCHMARKS.md` 3, 4) | `scripts/perf-record.sh`, `perf/sizes.tsv` | Runs within 300 s; mutants: stale record, over budget, missing line fail; `--update` passes. **Done** (2026-11-26, record at `afdb40d`): 12 gated lines (budget = recorded + 1 %, up to 64 B) and 3 host lines with budget `-` (`--hosts`: DVUI headless host, desktop `libhost.a` release and dist, from the last cargo build). A run takes 46 to 88 s (`--hosts` 88 s; each build 0 to 6 s), and each build is its own capped job of 600 s at most. Mutants: a budget under the size fails; `--update` refuses it; a removed line fails, `--update` then passes; a line with no key fails. Under the BM1 rule a stale record passes with the update line | - |
| BM1 | `scripts/ci.sh` step `sizes`; the gate word "sizes" means `perf-record.sh sizes` | `scripts/ci.sh` | `ci.sh --only sizes` green; BM0 mutants fail it. The gate fails only when a size goes over its budget; a smaller or different size prints a line that asks to update the record (or the step updates it in the same commit) (naming session, user preference, 2026-11-26). **Done** (2026-11-26): the step `sizes` after `release`, not in one scope (each build of `perf-record.sh` is its own 600 s job); `ci.sh --only sizes` green on a clean worktree at `afdb40d` (16 s). Mutants: counter + 1,200 B string fails (68,882 > 68,352 B); counter without its decrement button (-222 B) and runtime.js + 1 B pass and print the update line; restored, green | BM0 |
| BM1r | (rule, 2026-11-26, desktop and boink sessions) Updating `perf/sizes.tsv`: a commit with an intended size change under budget runs `perf-record.sh sizes --update` itself, on the master of that commit, and names the delta in its message. Over budget: the numbers and the reason go to the desktop session first; the agreed commit raises the budget line by hand | - | - | BM1 |
| CI1 | (finding from BM1, 2026-11-26) `scripts/ci.sh` `capped()` defaults `CI_TIMEOUT` to 1800 s per step, against the machine rule of 600 s at most per job. Set the default to 600 and split every step that needs longer (measure each step first) into capped parts, as e2e-web-1/2 were | `scripts/ci.sh`, `build.zig` (only for split steps), `tests/e2e/parts.txt` if needed | Every step under 600 s on this machine; `ci.sh --list` names the parts; full CI green. **Done** (2026-11-26: `CI_TIMEOUT` default 600, a larger value clamped to 600; `desktop-test` (514 s) split into `desktop-test-1` (unit sched fiberpf scripted net real) 131 s and `desktop-test-2` (ui sets allocs dev) 242 s, both pass; new `scripts/desktop.sh unit`; the other steps measured under 600 s, longest e2e-web-1 364 s, desktop-release-smoke 350 s, e2e-web-2 337 s, l3-sets 292 s; 5 flip desktop goldens reblessed (exit line: the batch part of 3533d86)) | - |
| CI2 | (finding, 2026-11-26) `desktop-test-2` in a fresh worktree hits the 600 s cap: the cold Blitz host build (2 min 12 s) plus `ui`, `sets`, `allocs` and `dev` (457 s warm). Move `dev` to its own step `desktop-test-3`, or build the host in its own step first, so each step fits cold | `scripts/ci.sh` | Each desktop step under 600 s from a cold worktree. **Done** (2026-11-26: both: a new step `desktop-host` (`scripts/desktop.sh host`) before the test parts, and `dev` in its own step `desktop-test-3`; `desktop-test-2` is `ui sets allocs`. Fresh worktree, empty cargo target dir, in order: `desktop-host` 131 s, `desktop-test-1` 268 s (the Rust unit-test build), `desktop-test-2` 141 s, `desktop-test-3` 129 s; all pass) | CI1 |
| BM2 | Run files `perf/runs/` with conditions; `scripts/bench.mjs`: release L3 and template columns, jfb selectors, TSV output | `scripts/bench.mjs`, `bench.sh`, `perf-record.sh` | One web run file committed | BM0 |
| BM3 | jfb entry `perf/jfb/boink-keyed/` (template jsbench, release-ops, `--opt=speed`); jsbench apps drop `lbl`/`remove` (jfb #634) | `examples/jsbench_tpl/`, `examples/jsbench.roc`, `tests/e2e/jsbench_test.roc`, `perf/jfb/` | web; allocs unchanged; sizes updated with reason | BM2 |
| BM4 | First local jfb run at jfb `0f4e789`, capped per group (`docs/BOINK_BENCHMARKS.md` 6.3); no upstream submission | `perf/runs/` | `isKeyed` clean; every group under its cap; run file committed | BM3 |
| BM5 | Desktop and DVUI run files (existing perf scripts, peak RSS, host bytes) | `perf-record.sh`, `perf/runs/` | One run file each | BM2 |
| BM6 | Docs point to `perf/`; CHANGELOG | docs | Links checked | BM4 |
| TB0 | The 100k example `examples/table100k` on today's code (`each_window` over a computed lens) and `tests/e2e/table100k_test.roc`: keys, hole calls and `stats.ms` per step as the baseline (docs/BOINK_TABLES.md 2.1, 6) | `examples/table100k/`, `tests/e2e/` | Baseline recorded in docs/BOINK_TABLES.md; render law | - |
| TB1 [C] | `View.computed_step` (incremental computed) on O5's `Derive` (docs/BOINK_TABLES.md 3.4) | `packages/core/View.roc`, `Lift.roc`, `TestHost.roc` | A step runs once per write that reaches it, `Same` wakes no reader; render law; sizes at most +300 B for an L3 app without it | K2 |
| TB2 [E][C] | The edit answer of an each: edits from a derive reader in place of a keys call; the check host verifies with the full keys; the window plan by length | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig`, `packages/core/Template.roc`, `Lift.roc`, `TestHost.roc` | Unit tests; a mutant that drops an `update` fails the render law; `each_window` byte-identical; sizes at most +400 B per host; calls; allocs; web; desktop; DVUI | TB1 |
| TB3 | `packages/table`: `Table` (rows, log, stamp), `Plan`, chunked index, step, `view`, `view_all`, `count` | `packages/table/` | `roc test`: incremental index equals a rebuild after random edits (200 seeds x 300 steps, step-limited); edit answers replay | TB2 |
| TB4 | The 100k example on the package; the gate run | `examples/table100k/`, `tests/e2e/`, `tests/desktop/` | Per edit: 0 keys calls, hole calls only for changed window rows, `stats.ms` under 1 ms (web release), bytes per edit under 16 KB and at most 2 x the 10k figure; render law; live 0; web; desktop | TB3 |
| TB5 | boink `{#table ... by= query= window= as o}` (boink session) | `zig/boink/src/{parse,gen,scope,lsp_analyze}.zig`, goldens | Goldens; boink-lsp-test; the template example passes TB4's test | TB4, K3, L1 |
| TB6 | Docs: writes doc 8, signals doc E4, README limits, CHANGELOG | docs | Links checked | TB5 |

## 7. Decisions recorded (were the open questions of revision 1)

| # | Question | Decision (user, 2026-11-24) |
|---|---|---|
| 1 | Quiet in DVUI | DVUI gets labels, then quiet goes (C4a to C4c), under the user's explicit exception to the freeze for this work |
| 2 | `Html` gates after a win on wide writes | Removed anyway (C3); the workaround is 3.1; the gate engine stays only while DVUI needs it (C4d) |
| 3 | `writes=` on `<boink:effect>` | Allowed: a promise checked by the check host, the first promise in templates (X2) |
| 4 | The place of `computed` | Not a field the user declares; K0 measures boink-owned places and records the decision before K1 |
| 5 | Size budget for H | 800 B per app (H3); H1 at most 300 B |

## 8. For BOINK_WRITES.md (to paste; not edited here)

Section 10, a new row of the table:

```
| Narrowing methods beside labels (quiet, the `focus_keyed` path, the `each_with` fingerprint, `Html` gates) | Decided 2026-11-24 (the user): consolidate on labels, no signals, no deprecation period; DVUI gets labels so quiet can go; `computed` with no user-declared field; `writes=` on `<boink:effect>` is the first promise in templates. Design and steps C0 to C5, K0 to K4, X0 to X3, H0 to H3: `docs/BOINK_CONSOLIDATE.md` |
```

Work queue, row 8:

```
| 8 | Consolidate on labels, then `computed`, `effect` and many places (decided 2026-11-24; built by the desktop session, one step at a time, with the boink session's agreement in its files). C0 done (gates win only on wide writes; no `each_with` resolves to all; quiet saves DVUI todos 0 calls; largest region 7 read paths). C1 to C3 remove the dead `focus_keyed` path, the `each_with` fingerprint and the `Html` gates (with a workaround for writes of all); C4 gives DVUI labels, then removes quiet, then decides the gate engine; K0 to K4 `computed` (K0 chooses a boink-owned place by measured cost); X0 to X3 `effect` (`task_of` with one template for all keys, a key read set, `writes=`); H0 to H3 many places (H-lite, boink's per-file fold, then region bits by a synthetic 1,000-place app) | `docs/BOINK_CONSOLIDATE.md` 6 | The row of each step | C1, C2: C0; C3: S5, S6; C4c: before A4 or after A10; K1: K0, A10; X0: K1, A9; H0: X3 |
```

## 9. C0 result

Measured 2026-11-24 on a clean worktree at `c9c87e7` (`.tmp/wt-c0`), roc nightly in `tools/roc/roc`. Scripts and probe copies: `.tmp/c0/` (`drive.mjs` steps a page and reads `app.stats` and `app.exports`; `build_a.sh`, `build_d.sh`, `size_b.sh`, `dvui_c.sh`, `desk.sh`; raw results `run_a*.jsonl`, `run_d.jsonl`, `build_a.log`, `size_b.log`, `dvui_c.log`, `desk-g*/`). The probe host of (b), (d) and (e) added one export `c0_probe` to the check host and two counters to `compile.zig`; it was reverted before the size builds. No tracked file changed except this one.

Method words. "Calls" is the sum over the steps of `app.stats.calls` (holes and keys holes; the engine counts `callText` and `callKeys`, not gate compares: [source] `hostlib/engine/engine.zig:637-660`, `:941`). "Allocs" and "bytes" are the sums of `stat_allocs` and `stat_alloc_bytes` (the last update of each step, check host). "Size" is the release wasm, `--opt=size` (`scripts/roc-build-app.sh ... release`). Steps: gates 4 (`#other #bump #edit #flip`, as `tests/e2e/gates_test.roc`), edits 14 (as `tests/e2e/edits_test.roc`), TodoMVC 12 and stress 360 (the steps of `scripts/boink-ops-diff.mjs`, fuzz seed 7).

### 9.1 (a) Gates

Probe copies [source: `.tmp/c0/probes/`]: `_main` is the app on `platforms/web/main.roc` (a gate compiles as its child); `_gates` on `platforms/web/gates.roc`; `eq1` replaces the labelled `each` by `each_eq` with no label scope; `eq2` puts `each_eq` inside the same label scope (TodoMVC `examples/todomvc/app.roc:184`; stress `examples/stress.roc:49` and `:203`). Command: `.tmp/c0/build_a.sh`, then `.tmp/c0/run.sh c0-check ...`.

| App, variant | Host | Calls | Keys | Allocs | Bytes | Size (B) | Render law |
|---|---|---|---|---|---|---|---|
| gates | gates | 14 | 10 | 24 | 817 | 80,466 | ok |
| gates_main | main | 51 | 27 | 51 | 1,452 | 78,261 | ok |
| edits | main | 210 | 147 | 252 | 10,498 | 92,899 | ok |
| edits | gates | 206 | 147 | 250 | 10,474 | 95,104 | ok |
| todomvc (labelled `each`) | main | 159 | 28 | 190 | 25,880 | 110,648 | ok |
| todomvc | gates | 159 | 28 | 190 | 25,880 | 112,853 | ok |
| todomvc eq1 (no scope) | main | 174 | 28 | 196 | 26,288 | 114,014 | ok |
| todomvc eq1 | gates | 170 | 29 | 200 | 26,690 | 116,219 | ok |
| todomvc eq2 (scope + gate) | main | 159 | 28 | 199 | 26,624 | 114,123 | ok |
| todomvc eq2 | gates | 155 | 29 | 203 | 27,026 | 116,328 | ok |
| stress (labelled `each`) | main | 1,876 | 631 | 3,442 | 231,696 | 138,653 | ok |
| stress | gates | 1,876 | 631 | 3,442 | 231,696 | 140,859 | ok |
| stress eq1 (no scope) | main | 1,922 | 493 | 3,616 | 241,357 | 143,120 | broken promise (read set) |
| stress eq1 | gates | 1,593 | 535 | 3,800 | 306,751 | 145,325 | broken promise (read set) |
| stress eq2 (scope + gate) | main | 1,876 | 631 | 3,446 | 232,136 | 143,183 | ok |
| stress eq2 | gates | 1,727 | 655 | 3,510 | 256,785 | 145,387 | ok |

Where the gate wins (eq2 on the gates host against the labelled `each` on main; per step, a second run, `run_a_stress.jsonl`, which gave stress eq2 1,729 calls against 1,727 in the first: the replies of `slow`, `fx` and `nap` land at different times):

| App | Steps that change | Calls main -> gates | What the step writes |
|---|---|---|---|
| stress | 58 port messages | 387 -> 276 | a subscription write (its scope; wide) |
| stress | 6 `#top`, 13 `#rev`, 12 `addtag` | 160 -> 121, 124 -> 100, 102 -> 87 | root writes of the list and item writes that the list labels do not narrow |
| stress | `inc`, `tag`, `ten`, `open`, `rotate`, `drop`, `clear` (118 steps) | 441 -> 483 | item writes: the gated `each` costs 1 more keys call per step than the stored labelled `each` |
| todomvc | step 8, `.toggle-all` | 19 -> 15 | a root write of every todo |
| edits | step 12, `#reset` | 21 -> 17 | a plain write with no label (all) |
| gates | every step | 51 -> 14 | the app has no labels at all |

| Fact | Value | Source |
|---|---|---|
| Gates host against main host, same app | +2,205 B (todomvc), +2,206 B (stress), +2,205 B (edits) | `build_a.log` |
| An `each_eq` form in the app, any host | +3,475 B (todomvc eq2), +4,530 B (stress eq2) on main | `build_a.log` |
| eq1 is not sound | removing the label scope breaks the item labels of `row_body` (`[].n` under no `/rows`): the check host reports a broken read set | `run_a.jsonl` |
| Desktop, earlier measure (Q11, reused) | gates off: -4,963 B of engine text, about -5 KB per app; desktop-test passes with gates off; with labels and reports `each_eq` saved no hole call and cost allocations | [source] `docs/gpu/blitz-design.md:1830` |
| Desktop, this run | equal calls and allocations; -4,979 B engine text with gates off (9.1.1) | `.tmp/c0/desk-g0/`, `desk-g1/` |

Result: gates win only where a write is wide ("all" or a subscription's scope): stress -8 % calls (1,876 -> 1,727), TodoMVC -2.5 % (159 -> 155), edits -2 % (210 -> 206). The price is +2.2 KB of host and +3.5 to 4.5 KB of app per app, +1 keys call on each item write, and more Roc allocation (stress +68 allocs, +25,089 bytes; TodoMVC +13 allocs, +1,146 bytes). So the C3 rule "if C0 finds a win" fires for wide writes only: open question 2 applies (default: keep `each_eq` and `focus_eq` as opt-in for "all" writes).

#### 9.1.1 (a) Desktop, `BOINK_ENGINE_GATES` 1 and 0

`scripts/desktop.sh test` and `ALLOC_RECORD=1 scripts/desktop.sh allocs` in the clean worktree, each in its own capped scope (`.tmp/c0/desk.sh 1`, then `0`; logs `.tmp/c0/desk-g1/`, `desk-g0/`):

| Measure | Gates 1 (default) | Gates 0 | Source |
|---|---|---|---|
| desktop-test | all passed (exit 0) | all passed (exit 0) | `desk-g*/test.log` |
| `SCHED_CALLS` ticker (limit 233) | 202 | 202 | `test.log` |
| sets: TodoMVC template, 39 steps | 863 -> 520 | 863 -> 520 | `test.log` |
| sets: scopes, 29 steps | 304 -> 112 | 304 -> 112 | `test.log` |
| Hole calls in the goldens of the ui, sched and sets scripts | pass | pass (same goldens) | `test.log` |
| `tests/desktop/alloc_limits.txt` lines recorded | 25 | 25, identical | `desk-g*/allocs.txt` (`diff`) |
| Engine text (`size libboink_engine.a`) | 299,191 B | 294,212 B (-4,979) | `size -t` |
| `libhost.a` | 214,378,070 B | 214,338,806 B (-39,264) | `ls -l` |

Result: on the desktop no test, call count or allocation depends on the gates (no desktop app or script uses a gated form); gates off saves 4,979 B of engine text. This agrees with Q11 (-4,963 B then).

### 9.2 (b) The `each_with` fingerprint

Slots of kind `SLOT_EACH_DEPS` and those whose `deps` is ALL (the only ones that call the fingerprint, [source] `hostlib/engine/engine.zig:1008`), at load, check host with the probe (`run_d.jsonl`):

| App | `each_with` slots | Of them "all" |
|---|---|---|
| `examples/shared/app.roc` | 1 | 0 |
| `examples/outer_tpl` | 1 | 0 |
| `examples/widgets` (`Ui.select`, `Ui.tree`) | 2 | 0 |
| The other 37 web examples | 0 | 0 |

Size without the fingerprint: `Lift.each_with` with `|_, _, _| ""` in place of `Str.inspect(sh.read(s))` ([source] `packages/core/Lift.roc:211`) and boink's outer-field hole as `""` ([source] `zig/boink/src/gen.zig:2445-2461`); host unchanged (`.tmp/c0/nofp.py`, `size_b.sh`):

| App | HEAD (B) | No fingerprint (B) | Change |
|---|---|---|---|
| shared | 97,147 | 91,963 | -5,184 |
| outer_tpl | 68,097 | 64,613 | -3,484 |
| widgets | 315,320 | 310,235 | -5,085 |
| counter (control) | 65,452 | 65,452 | 0 |
| todomvc (control) | 110,648 | 110,648 | 0 |

Result: no slot in the repository watches all, so C2 changes no refresh of an example; it saves 3.5 to 5.2 KB in each app that has an `each_with` (the `Str.inspect` of the shared type), and the engine part (`watchChanged`) more [inferred].

### 9.3 (c) DVUI todos with and without `.quiet()`

`examples/dvui/todos.roc` against a copy without `.quiet()` on the input (`examples/dvui/todos.roc:45`), the steps of `tests/dvui/scripts/todos.txt` with its `expect calls` lines taken out, headless engine host (`zig build dvui-test`, `.tmp/c0/dvui_c.sh`):

| Variant | Mount | 19 steps, calls per step | Sum |
|---|---|---|---|
| with `.quiet()` | 5 | 4 7 4 7 4 7 4 5 7 7 7 5 5 4 7 4 4 5 5 | 102 |
| without `.quiet()` | 5 | 4 7 4 7 4 7 4 5 7 7 7 5 5 4 7 4 4 5 5 | 102 |

Result: the hint saves no hole call in this app. Its list is a gated `Dvui.each` ([source] `packages/dvui/Dvui.roc:1332`): the gate already skips the unchanged list after a draft write [inferred from the equal counts]. The same holds for the two copies of this input (`examples/dvui/tailwind/todos.roc:83`, `tests/dvui/apps/todos_css.roc:55`) [inferred: same view, not run]. For C4, "the hole calls as in C0 (c)" is a gate that holds with `Prop.quiet` as the identity.

### 9.4 (d) Read paths

Probe: `Compiler.readPaths()` (app-wide read paths), the paths kept in `PATH` (read and write), and per live engine template the read bits of its holes and slots that are not ALL (`popcount`, bit 63 counted as an overflow); per region over every template compiled so far (engine template and its innermost label scope, `c.scope`, paths read under two regions counted in each; label scopes compile inline into their parent template, [source] `hostlib/engine/compile.zig:869-870`). At load unless stated. Examples with no labelled read (readPaths 0): await, chat, counter, debounce, drops, fetch, gates, jsbench (3 write paths), keyboard, keys, modal, navigation, ports, search, sockets, structured, subs, tables, tasks, time, upload, biglist, calculator_tpl.

| App | Read paths (app) | Paths kept | Templates | Most read paths in one template | Regions | Most read paths in one region | Overflow |
|---|---|---|---|---|---|---|---|
| stress_tpl | 11 | 17 | 8 | 7 | 6 | 7 | 0 |
| stress (after 360 steps) | 7 | 12 | 12 | 6 | 18 | 2 | 0 |
| stress | 7 | 12 | 8 | 6 | 13 | 2 | 0 |
| todomvc_tpl | 7 | 7 | 6 | 4 | 5 | 4 | 0 |
| parts_tpl | 7 | 8 | 2 | 5 | 5 | 3 | 0 |
| outer_tpl | 5 | 5 | 2 | 4 | 2 | 4 | 0 |
| blocks | 4 | 6 | 5 | 3 | 6 | 1 | 0 |
| copies | 4 | 5 | 4 | 4 | 7 | 2 | 0 |
| jsbench_tpl | 4 | 6 | 2 | 4 | 2 | 4 | 0 |
| todomvc (after 12 steps) | 3 | 4 | 15 | 2 | 17 | 1 | 0 |
| todomvc | 3 | 4 | 4 | 2 | 6 | 1 | 0 |
| hydrate | 3 | 4 | 8 | 2 | 6 | 1 | 0 |
| promises | 3 | 4 | 2 | 3 | 4 | 1 | 0 |
| scopes | 3 | 4 | 3 | 3 | 4 | 1 | 0 |
| shared | 3 | 4 | 3 | 3 | 5 | 2 | 0 |
| svg | 2 | 3 | 8 | 2 | 5 | 1 | 0 |
| widgets | 2 | 3 | 14 | 1 | 4 | 1 | 0 |
| edits | 1 | 4 | 4 | 1 | 2 | 1 | 0 |
| review | 1 | 2 | 10 | 1 | 2 | 1 | 0 |

Per .boink file before boink's fold (`pathBit` folds past 64 paths, [source] `zig/boink/src/gen.zig:1372-1382`; probe: every distinct path asked for, read and write together, `boink emit`):

| File | Paths asked | Kept | Folded |
|---|---|---|---|
| `examples/stress_tpl/Stress.boink` | 17 | 17 | 0 |
| `examples/parts_tpl/Parts.boink` | 8 | 8 | 0 |
| `examples/todomvc_tpl/TodoMvc.boink`, `examples/desktop/todomvc_tpl/TodoMvc.boink` | 7 | 7 | 0 |
| `examples/jsbench_tpl/Bench.boink` | 6 | 6 | 0 |
| `examples/outer_tpl/Outer.boink` | 5 | 5 | 0 |
| `examples/parts_tpl/Counter.boink` (a component, emitted alone) | 0 | 0 | 0 |
| Largest in `tests/boink/` (`wide/Wide.boink`) | 30 | 30 | 0 |

Result: the biggest template app (stress_tpl) has 11 read paths and the biggest L3 example (stress) 7, against 63; the largest engine template has 7 and the largest region 7. Nothing overflows, and boink folds no path today. No example needs H; H0's synthetic app (1,000 places) is the only case past the cap.

### 9.5 (e) `SLOT_KEYED` slots

| Where | `SLOT_KEYED` slots |
|---|---|
| Each of the 40 web examples, at load | 0 |
| gates, edits, TodoMVC, stress after their steps | 0 |

Result: 0, as expected. C1 may remove the `focus_keyed` engine path (the slot kind stays only in `compile_html_test.zig:150`, a test to change with C1 [source]).

### 9.6 What it means for the plan

| Step | Effect |
|---|---|
| C1 | Go: (e) is 0 everywhere |
| C2 | Go: no `each_with` slot resolves to all; sizes of shared, outer_tpl, widgets fall 3.5 to 5.2 KB (widgets is a third app the C2 gate row did not list) |
| C3 | Desktop: gates off changes nothing but size (-4,979 B engine text), so `gates=false` as the desktop default holds. Web: gates win only on wide writes and lose on item writes (+1 keys call), with more allocations and +5.7 to 6.7 KB per app. Revision 2: the user removes `each_eq` and `focus_eq` from `Html` anyway; the workaround for writes of all is 3.1 |
| C4 | `.quiet()` saves 0 calls in DVUI todos. Revision 2: DVUI gets labels first (C4b), then quiet goes (C4c); C4a records the baseline of every DVUI script |
| H0 | Input (revision 2: H runs last, with H-lite first, 5.2): the biggest app has 11 read paths (stress_tpl), the biggest template and region 7, no fold. H0 to H3 matter only for apps larger than any example; the synthetic app is the only evidence |
| Base | Measured at `c9c87e7`; `c79d3a5` (S2 to S4) changed the flavor files, not the engine or the forms measured |

### 9.7 C3 result

Measured 2026-11-24 in a clean worktree at `e9bf906` with only the C3 changes (`.tmp/wt-c3`; baseline worktree `.tmp/wt-c3base` at `e9bf906`). Logs: `.tmp/c3/`.

| Gate | Result |
|---|---|
| `Html` exports | 68 -> 64: `each_eq`, `focus_eq`, `memo`, `each_policy` gone. No `Html.` use of them is left; the `TestHostTests` gate expects use the `Lift` forms |
| Release wasm, 78 apps (`-Dboink-release`, `--opt=speed`) | 75 byte-identical; `gates` gone; `edits` 148,701 -> 147,297 B (its second list is an `each` in a label scope; same keys and calls in `edits_test`); `parts_tpl` same size, 4 bytes differ: table slots 36 and 37 swap two entries, where function 291 only calls function 210 with the same arguments (same behaviour) |
| Flavors | `boink flavor --list --platform=web` has 9 rows (was 12); golden `tests/boink/flavor/` passes; unit test `Axes.parse("gates")` is `UnknownAxis` (fails with the `gates` field put back) |
| `zig build boink-test`, `boink-lsp-test`, `test` | pass |
| e2e-web-1, e2e-web-2 | 25 and 26 tests pass, 273 s and 283 s (`upload_test` moved to part 1 to balance) |
| l3-sets, parity-web | 21 passed; all scripts passed |
| `zig build release` | 4 bundles (`boink`, `boink-html`, `boink-signals`, `boink-signals-check`) |
| Desktop (`BOINK_ENGINE_GATES` now off by default) | desktop-test passes; `SCHED_CALLS` ticker 202 (limit 233), as before; 25 alloc lines, identical; engine text 299,303 -> 294,324 B (-4,979); `libhost.a` 214,475,238 -> 214,399,304 B (-75,934) |
| DVUI | dvui-check, dvui-test-engine, dvui-test pass |

### 9.8 C1 result

Measured 2026-11-25 in a clean worktree at `8f4c319` with only the C1 changes (`.tmp/wt-c1`; baseline worktree `.tmp/wt-c1base` at `8f4c319`). Logs: `.tmp/c1/`.

| Item | Result |
|---|---|
| Engine | Op 7 with `n` 0 and no label mark is a plain scope: its child, with the sets of the scope around it (a pair scope goes through to its child) [source: `hostlib/engine/compile.zig`, `node`]. `SLOT_KEYED`, the block kind `keyed`, the sibling skip, `childOn` and the `focus_keyed` line of the debug check are gone; an origin step is always an item |
| `TestHost` | Every `View.Keyed` is a plain scope; `LKeyed` and the step `Key` are gone |
| Tests | `hostlib/engine/engine_scope_test.zig`: a write in one plain scope refreshes the hole of its sibling, one block, no slot. Two `compile_html_test.zig` tests: no slot (HTML), the sets of the scope around (sets). A `TestHost.roc` expect: a write in scope "a" refreshes scope "b". Mutants: the old engine path fails 3 engine tests (the sibling hole stays "b0"); without the plain-scope case (an unknown kind, all) the sets test fails; the old `TestHost` fails the expect |
| Release wasm, 77 apps (`-Dboink-release`, `--opt=speed`) | 39 boink apps smaller by 553 to 577 B (counter 75,975 -> 75,398; todomvc 158,517 -> 157,944; widgets 488,130 -> 487,558); the 38 reference apps (Joy, calculator) byte-identical |
| `zig build test`, `boink-test` | pass |
| e2e-web-1, e2e-web-2 | 25 and 26 tests pass |
| l3-sets, `boink-ops-diff.sh`, parity-web | 21 passed; the ops-diff lines are the same as at the baseline (todomvc 200 -> 149, jsbench 12027 -> 12015, stress 6571 -> 3948); all scripts passed |
| Desktop | desktop-test passes; `SCHED_CALLS` ticker 202 (limit 233); 25 alloc lines, identical; engine text 294,324 -> 291,966 B (-2,358) |
| DVUI | dvui-check, dvui-test-engine, dvui-test pass |

### 9.9 C2 result

Measured 2026-11-25 in a clean worktree at `33f8473` with only the C2 changes (`.tmp/wt-c2`; baseline worktree `.tmp/wt-c2base` at `33f8473`); `zig build test`, desktop and DVUI ran at `6e079cb` with the same engine and core files (M3 changed only boink). Logs: `.tmp/c2/`.

| Item | Result |
|---|---|
| Engine | `watchChanged` calls no hole for an `each_with` slot: a write that reaches its `deps` (all when unlabelled; every write without sets) refreshes all items, an item write too. The debug check does not compare a fingerprint [source: `hostlib/engine/engine.zig`, `watchChanged`, `verifySlot`] |
| Core | `Lift.each_with` gives `""` as its watched hole; `TestHost` keeps `AllItems` (no hole call) in place of `HasDeps` |
| boink 0.14.1 | The outer-field `{#each}` hole is `""` (one arm for each list, no dedup); goldens: the version line, and `Features.roc` arm 6 |
| Tests | `hostlib/engine/engine_each_with_test.zig`: an unlabelled `each_with`, a row write of the shared state shows in all 3 rows, then a root write; with and without sets. `SharedTests.roc`: a row write calls 4 holes (keys, 3 rows; was 3 with the fingerprint) and writes 1; a row write of the shared state shows in every row. Mutants: the old `watchChanged` with a constant fingerprint fails both engine tests (row r1 stays "a"); the old `TestHost` fails 3 `SharedTests` expects (`:46`, `:52`, `:64`) |
| Release wasm, 78 apps (`-Dboink-release`, `--opt=speed`) | shared 125,124 -> 118,014 (-7,110); widgets 487,558 -> 480,379 (-7,179); outer_tpl 75,536 -> 71,117 (-4,419); the 37 other boink apps -12 B (`watchChanged`); the 38 reference apps byte-identical |
| Calls | `SHARED_BUY_CALLS` 23 and `OUTER_MARK_CALLS` 100 unchanged (their lists are labelled); `boink-ops-diff.sh` lines the same as at the baseline (todomvc 200 -> 149, jsbench 12027 -> 12015, stress 6571 -> 3948); l3-sets 21 passed |
| `zig build test`, `boink-test`, `boink-lsp-test` | pass |
| e2e-web-1, e2e-web-2, parity-web | 26 and 26 tests pass (allocs in limits); all scripts passed |
| Desktop | desktop-test passes; `SCHED_CALLS` ticker 202 (limit 233); 25 alloc lines, identical to C1; engine text 291,966 -> 291,835 B (-131) |
| DVUI | dvui-check, dvui-test-engine, dvui-test pass |

### 9.10 C4a result: the DVUI baseline

Measured 2026-11-25 in a clean worktree at `3bffa81` (`.tmp/wt-c4base`), headless and DVUI testing hosts. Logs and scripts: `.tmp/c4/` (`measure.sh`, `calls.py`; `engine-base.log`, `walk-base.log`, `sched-goldens-base.txt`, `dvuitest-base.log`, `real-base.log`). "Calls" is the hole calls (holes and keys holes) the driver prints for each event; a sum is over the events of one script. `--opt=speed` and `dev` give the same counts, and so do `BOINK_LAYOUT=dvui` and `BOINK_SCALE=2`.

| Host (gate) | App (script) | Mount | Events | Sum of calls |
|---|---|---|---|---|
| engine (`dvui-test-engine`; the walk gives the same) | counter | 1 | 6 | 6 |
| | todos | 5 | 19 | 102 |
| | signup | 9 | 10 | 90 |
| | lists | 17 | 28 | 207 |
| | gates | 12 | 4 | 14 |
| | pages | 1 | 10 | 46 |
| walk only (`dvui-test-walk -Ddvui`) | todos-look (todos, todos_css, todos with `BOINK_CSS_FULL`) | 5 | 9 | 49 each |
| | todos-tw (`examples/dvui/tailwind/todos.roc`) | 8 | 7 | 65 |
| | signup (the walk's slider drag is more events) | 9 | 10 | 126 |
| | css | 9 | 11 | 10,056 |
| | tailwind (kitchen) | 4 | 4 | 16 |
| | extras | 4 | 96 | 1,009 |
| | textsync | 7 | 10 | 70 |
| | layout | 2 | 12 | 65 |
| | styled | 4 | 2 | 8 |
| | windows | 6 | 5 | 27 |
| | overlays | 7 | 21 | 168 |
| | controls | 8 | 17 | 224 |
| | cull | 200,001 | 5 | 11 |
| | flexgrid | 10,002 | 1 | 1 |
| | widgets3 | 5 | 28 | 1,397 |
| sched (`dvui-test-sched` goldens, seeds 0 to 20) | chat | 4 | 6 | 24 |
| | checks | 11 | 8 | 24 |
| | crash (scopes.roc) | 2 | 13 | 13 |
| | dashboard | 3 | 2 | 6 |
| | lists | 17 | 9 | 59 |
| | mirrors | 3 | 2 | 6 |
| | notes | 5 | 10 | 50 |
| | rules | 18 | 23 | 169 |
| | scopes | 2 | 18 | 18 |
| | search | 5 | 9 | 45 |
| | signup | 9 | 4 | 36 |
| | ticker | 10 | 5 | 32 |
| | uploads | 1 | 7 | 6 |
| headless runner (`dvui-test`, CI form) | search (`search.test.txt`, seeds 0 to 20) | 5 | 5 | 25 |
| real (`dvui-test-real`) | stdio, lines, tool, pureloop, fsprobe, wsprobe; dashboard, search, uploads, checks, signup, chat, ticker | - | - | Not printed (wall clock); all passed |

Other numbers: the headless release host (`zig build dvui-release`, stripped `libhost.a`) is 3,528,508 B. The DVUI hosts count no allocations; every script ends with 0 live Roc allocations (checked by the driver).

### 9.11 C4b result: DVUI labels

Measured 2026-11-25 in a clean worktree at `3bffa81` with only the C4 files (`.tmp/wt-c4`). Logs: `.tmp/c4/*-after.log`.

| Item | Result |
|---|---|
| Host | `sets = true` in the DVUI adapter (`platforms/dvui/host/engine/engine.zig`): the shared engine reads the read and write sets. With no labels every hole and handler is all, so only labelled parts change; `setsMode` clears the quiet bit outside `on_select`, so `.quiet()` changes nothing now (the calls of 9.3 hold with it as the identity). No engine file changed |
| Task writes | A task keeps the write set of the handler or task node that started it (`E.actWrites`, the engine's `ACT_DEPS`; from a running task, its parent's; at init, all), and its writes, a Ctx write from a handler and a defer refresh with that set (`taskWrite`, `taskWriteCommit`; `platforms/dvui/host/tasks.zig`), as the desktop adapter does (`boink_engine_act_writes`). A task node in a `switch` branch (`task_of`, `load`) keeps all: a branch template has no label scope around it |
| API | `Dvui.scope(labels, child)` (`Lift.scope`) and `Prop.writes(labels)` (each handler's `Attr.writes`), with docs; no `=` labels (the DVUI host has no edit reports) |
| Apps | Labels in `examples/dvui/todos.roc`, `examples/dvui/tailwind/todos.roc`, `tests/dvui/apps/todos_css.roc` (the window in `scope("todos dark")`, the input in `scope("/draft")`, the list and the footer in `scope("todos")`), `examples/dvui/signup.roc` (one scope per field; the button in `scope("name email agree status")` with `.writes("status")`), `examples/dvui/search.roc`, `tests/dvui/apps/lists.roc`. The `.quiet()` calls stay (C4c). The other apps have no labels: their calls are equal |
| Goldens | `tests/dvui/sched/{search,lists,signup}.expected` and `examples/dvui/search.test.expected`: only hole counts (and, in search, the line numbers after two new `expect calls` lines) changed |

Hole calls, after (every event of every script equal or lower than 9.10: `.tmp/c4/cmp.py`, 12 engine runs, 90 walk runs, 13 sched goldens):

| App (script) | 9.10 | After | Calls per event, after |
|---|---|---|---|
| todos (engine, walk) | 102 | 76 | 1 7 1 7 1 7 1 5 6 6 6 4 4 1 7 2 2 4 4 |
| todos-look (todos, todos_css, full CSS) | 49 | 36 | 1 7 1 7 1 7 6 2 4 |
| todos-tw | 65 | 42 | 1 10 1 10 1 10 9 |
| signup (engine) | 90 | 22 | 2 3 3 2 1 2 2 2 2 3 |
| signup (walk) | 126 | 30 | - |
| lists (engine, walk) | 207 | 89 | 2 2 2 2 2 5 5 3 7 9 2 3 2 2 2 1 1 2 6 1 1 3 2 5 5 3 2 7 |
| lists (sched) | 59 | 29 | 5 3 2 6 6 2 1 1 3 |
| search (sched) | 45 | 32 | 5 5 5 5 5 2 2 2 1 |
| signup (sched) | 36 | 9 | 2 3 2 2 |
| search (`search.test.txt`) | 25 | 18 | 5 5 5 2 1 |
| every other app and script | as 9.10 | equal | - |

Typing in the query of search stays 5: the load's task node is in a `switch` branch, so its `Loading` write is all.

| Gate | Result |
|---|---|
| Tests (each fails without its change) | `tests/dvui/scripts/todos.txt` (typing 1 call, toggle 6, remove 4, theme 2), `signup.txt` (name 2; the submit click 2: `.writes`), `lists.txt` (sort 2, query 2, `/sync` 1), `tests/dvui/sched/search.txt` (2 new `expect calls`: the handler's write and its task's write), and two `expect` in `packages/dvui/Dvui.roc` (`.writes` puts its labels after each handler's event only; `scope` renders its child) |
| Mutants (`.tmp/c4/mut-*.log`) | `sets = false`: todos.txt fails (typing 4 calls, not 1) and sched search.txt fails (5, not 2). `actWrites` all: sched search.txt fails after the task write (5, not 2). `Prop.writes` the identity: signup.txt fails at the submit click (6, not 2). `Dvui.scope` the identity: todos.txt fails (4, not 1). A wrong label (the footer in `scope("/draft")`, todos.txt without its `expect calls`): the toggle leaves the footer stale ("3 left") and the driver's render law fails at that event |
| Check host | Every DVUI script runs the debug check (`CHECK` in every DVUI build): no broken read set is reported in any engine, walk, sched, real or runner script |
| dvui-check, dvui-smoke, dvui-test-engine, dvui-test-sched (seeds 0 to 20), dvui-test-real, dvui-test-walk -Ddvui, dvui-test (search, seeds 0 to 20) | pass |
| `zig build test` (covers `tests/dvui/scripted`) | pass |
| Size | Headless release host (`zig build dvui-release`, stripped `libhost.a`) 3,528,508 -> 3,555,484 B (+26,976 B: the engine's set code, now compiled in) |
| Outside DVUI | No file outside `platforms/dvui`, `packages/dvui`, `examples/dvui`, `tests/dvui`, this doc and the CHANGELOG changed: the web and desktop builds, their sizes and allocations are those of `3bffa81` |
| `tests/dvui/real/run.sh` | The TERM trap now exits after the clean-up (as `tests/desktop/real/run.sh` since `0b2fc36`) |

### 9.12 C4d result: DVUI with labels, gates on and off

Measured 2026-11-25 in clean worktrees at `24d52e3` (C4b included). Scripts and logs: `.tmp/c4d/` (`measure.sh`, `step.sh`, `calls.py`, `sums.py`; `*-on.log`, `*-off2.log`, `walk-off3.log`, `engine-off4.log`; the probe diff `off.patch`). Every build ran capped (16 GB, no swap) in the shared lock.

| Variant | Where | What changed (probe copy only) |
|---|---|---|
| On | `.tmp/wt-c4d` | Nothing (HEAD). Its calls equal 9.11 on every engine and sched run (`cmp.py` both ways) |
| Off | `.tmp/c4d/wt-off` | `gates = false` in the DVUI adapter (`platforms/dvui/host/engine/engine.zig:113`); `Dvui.roc` on the plain forms: `each`, `each_computed` -> `Lift.each_computed`; `focus` -> `Lift.focus`; `memo` -> `Lift.focus` with a read-only lens; `each_with`, `each_shared` -> `Lift.each_with`; `table`, `reorder`, `toasts`, `tree_view` -> `Lift.each` (`each_policy` kept: no plain form, no DVUI user). `expect calls` lines removed and the sched runner prints the seed-0 output, so every script runs to its end |
| Off, labels | Off, plus | `cull`: `.keeps_items()` on insert, remove, last first; `flexgrid`: the list in `Dvui.scope("items")`, `widen` with `.writes("wide")`; `lists`: `.keeps_items()` on the 4 moves and the 3 filter buttons |

Hole calls, sum over the events of each script (mount equal in every variant; "-" is not run):

| App (script) | Labels at HEAD | On | Off | Off, labels | Where off costs more |
|---|---|---|---|---|---|
| counter, todos, signup, pages (engine); todos-look, todos-css, todos-full, todos-tw, tailwind, textsync, layout, styled, windows, overlays, controls (walk); chat, dashboard, mirrors, notes, search, signup (sched); search (`search.test.txt`) | todos, signup, search: yes; others: no write that misses a list | as 9.11 | equal | - | nowhere |
| lists (engine, walk) | yes | 89 | 197 | 107 | moves and filters (fixed by `.keeps_items()`); 4 task writes, +18: the item's `row` task (2 -> 5, 3 times) and the `task_of` write in a `switch` branch (6 -> 15, X1) |
| gates (engine, walk) | no (the gate engine's own test) | 14 | 51 | - | every event: it tests the gates |
| cull (walk, 100,000 rows) | no | 11 | 800,017 | 11 | insert (2 times), remove and last first refresh every row |
| flexgrid (walk, 10,000 rows) | no | 1 | 10,002 | 1 | `widen` refreshes every row |
| widgets3 (walk) | no | 1,397 | 7,575 | - | 5 clicks in the 1,226-row tree, the column drag (12 -> 80) |
| css (walk) | no | 10,056 | 20,093 | - | `nosib` after `more` (5 -> 10,006) |
| extras (walk) | no | 1,009 | 1,988 | - | 3 events at 303 (from 3), table and list pages |
| rules (sched) | no | 169 | 374 | - | every root click 7 -> 18 |
| uploads, checks, ticker, scopes, crash (sched) | no | 6, 24, 32, 18, 13 | 35, 49, 50, 36, 28 | - | writes outside the list refresh it |
| lists (sched) | yes | 29 | 56 | - | moves (as the engine script) |

| Measure | On | Off | Source |
|---|---|---|---|
| Live Roc allocations at the end | 0 in every engine, walk, sched and runner script | 0 in every script (also "off, labels") | `passed: ... live 0` lines |
| Render law | holds after every event | holds after every event (also "off, labels") | the drivers' `law after each` |
| Check host (`CHECK`, every DVUI build) | no broken read set | no broken read set, also with the new probe labels | the logs (no `check:` line) |
| dvui-test-real, dvui-test (search, seeds 0 to 20) | pass | pass | `real-*.log`, `dvuitest-*.log` |
| dvui-check | pass | 1 fail: `tests/unit/dvui/Todos.roc:124` (the `TestHost` evals of the plain `Dvui.each`: the unit test expects the gated counts) | `check-off.log` |
| Headless release host (stripped `libhost.a`) | 3,555,484 B | 3,546,620 B (-8,864 B) | `size-on.txt`, `size-off.txt` |

Decision: keep the gate engine and the `Lift` gated forms for now. DVUI still needs them.

| App or case | Why it needs a gate now | What would make the gate unnecessary |
|---|---|---|
| cull, flexgrid | no labels and no shape hints: a write outside the list, or a list change that keeps its items, refreshes all 100,000 or 10,000 rows | measured: `.keeps_items()` and one scope give the same calls with no gate (11 and 1) |
| widgets3, css, extras, rules, uploads, checks, ticker, scopes (also the crash script) | no labels: every handler and task writes all | labels in these apps, as in C4b [inferred from cull and flexgrid] |
| lists, a task node in an item (`Dvui.task("row", ...)`) | its write refreshes every visible item; the gate sees them equal | an item task write that keeps the item's origin [inferred; not measured] |
| lists, a task node in a `switch` branch (`task_of`) | its write is all (9.11; search has no gated list, so its calls are equal off) | X1 (the effect branch takes its parent's label scope) |
| gates (`tests/dvui/apps/gates.roc`) | it is the test of the gate engine | it goes with the gate engine |

Measure again (C4d again) when the unlabelled DVUI apps of this table have labels and X1 is done. If "off, labels" is then equal on every script, write the removal step: the gate engine in `hostlib/engine/compile.zig` and `engine.zig`, the `Lift` gated forms (`each_eq`, `each_eq_computed`, `focus_eq`, `each_policy`, `memo`, `each_with_eq`, `each_shared_eq`), `View.Gate`, `Template.gates`, the DVUI adapter's `gates`, `tests/dvui/apps/gates.roc`; it touches `hostlib/engine` and `packages/core`, so it goes after A10.

The no-sets path: DVUI does not use it since C4b (`sets = true`). Its users are the test-only web `release-nosets` host (the baseline of `scripts/boink-ops-diff.sh`), `BOINK_ENGINE_SETS=0` in `platforms/desktop/host/build.rs:50` and the engine unit tests with `sets = false`. It is not unused, so C4d does not remove it; the 3 row "review after C4b" stays open for its owner.

### 9.13 H0 result

Measured 2026-11-25 in a clean worktree at `326d8c4` (`.tmp/wt-h0`) with `experiments/h0-places/probe.patch` (a read path probe, and the allocator change of the finding below), check host, headless Chromium. Generator, driver, models and how to run: `experiments/h0-places/README.md`. Logs and results: `.tmp/h0/` (`run-<shape>.jsonl`, `result-<shape>.json`, `time-<shape>.txt`). Command: `experiments/h0-places/run.sh .tmp/wt-h0 8939 wide1k deep1k`, then `... 8940 wide10k`.

Shapes (L3, `scope("c7", focus(lens, comp))` around a shared view, one text hole per place in `scope("f3", ...)`, as `examples/stress.roc`; plus a list `rows` of 10 items). "Deep" is depth 3 with fan-out 10, not 1,000 levels (Roc issue 11698).

| | wide1k | deep1k | wide10k |
|---|---|---|---|
| Model | 50 components x 20 fields | 10 roots x 10 groups x 10 fields | 500 components x 20 fields |
| Read paths | `c7.f3` | `r3.m7.f2` | `c7.f3` |
| Holes (places, rows, keys) | 1,011 | 1,011 | 10,011 |
| Ops in the op list | 7,312 | 7,272 | - |
| Build (`--opt=speed`, wasm) | 85.4 s, 1.51 GB peak | 281.4 s, 2.15 GB peak | killed by the 1,500 s timeout, 10.4 GB at 23 min (under the 16 GB cap); shape stopped |
| Wasm | 880,942 B | 909,613 B | - |

The script: 100 writes, seed 7: 70 field writes (the "+" of one place), 15 item writes (`[].n` of one row), 15 root field writes (the "0" of a component or root: `c7`, `r3`). Ideal: the holes whose read path overlaps the written path (1, 1, and 20 or 100).

Hole calls (`app.stats.calls` after each write; "H-lite" and wide10k "today" are the models of `analyze.py`; the today model gives the measured calls of every write of both 1,000 shapes exactly, and the probe's counts):

| Shape | Ideal | Today: total | Today: per write min / median / max | Today: extra | H-lite: total | H-lite: per write min / median / max | H-lite: extra | Region bits: extra |
|---|---|---|---|---|---|---|---|---|
| wide1k | 385 | 99,699 | 940 / 1,011 / 1,011 | 99,314 | 1,694 | 1 / 20 / 20 | 1,309 (77 % of its calls; 3.4 x ideal) | 0 |
| deep1k | 1,585 | 99,751 | 940 / 1,011 / 1,011 | 98,166 | 8,162 | 1 / 100 / 100 | 6,577 (81 %; 4.1 x ideal) | 0 |
| wide10k (models) | 385 | 1,000,035 | 9,940 / 10,011 / 10,011 | 999,650 | 657,215 | 1 / 8,760 / 8,760 | 656,830 (99.9 %) | 0 |

Per kind of write (ideal / today / H-lite):

| Shape | 70 field writes | 15 item writes | 15 root field writes |
|---|---|---|---|
| wide1k | 70 / 70,486 / 1,379 | 15 / 14,100 / 15 | 300 / 15,113 / 300 |
| deep1k | 70 / 70,486 / 6,647 | 15 / 14,100 / 15 | 1,500 / 15,165 / 1,500 |
| wide10k (models) | 70 / 700,770 / 534,540 | 15 / 149,100 / 15 | 300 / 150,165 / 122,660 |

Read paths today (probe `h0_probe`, at load):

| Shape | Distinct read paths | With bit 63 | Kept paths (read and write) | Write paths that are all |
|---|---|---|---|---|
| wide1k | 1,002 | 939 | 63 | 989 of 1,051 |
| deep1k | 1,002 | 939 | 63 | 949 of 1,011 |
| wide10k (model) | 10,002 | 9,939 | 63 | 10,439 of 10,501 |

What it says:

| Item | Result |
|---|---|
| Today | Every write calls 940 to 1,011 holes of 1,011 (wide10k: about 10,000): a write past the 63 kept paths is all, and every other write wakes the 939 read paths on bit 63. An item write calls its row and the 939. Only the first 2 components and most of the third (deep: the first 6 groups of `r0`) have exact bits |
| H-lite (H1) | Exact for item and root field writes. A field write wakes its siblings under the kept root (19 in wide, 99 in deep); the next 12 (wide) or 52 (deep) read paths in compile order keep exact bits, so a few field writes are exact. Wide10k: 438 of 500 roots get no bit, so a field write there wakes all 8,760 holes on bit 63. Extra calls 77 %, 81 %, 99.9 %: far over the 5 % rule of 5.2 on every shape, also the two the paper said H-lite would pass |
| Region bits (H3) | 0 extra by design; each place here is its own region (innermost label scope) with 1 read path, so no region is near 63. Regions: about 1,000 or 10,000, at 252 + 28 B each [inferred from 5.1]: about 0.3 MB or 2.8 MB of engine state |
| Decision input | By 5.2, H3 is needed: H-lite alone fails every shape. H-lite still removes 98 % and 92 % of today's calls on the 1,000 shapes (99,699 to 1,694; 99,751 to 8,162) and 34 % on wide10k |

Finding (not H): with today's allocator, an op list of more than about 1,450 ops loses its tail on both web hosts (check and release). In wide1k at `326d8c4` the root template used 1,501 of 7,312 ops (from op 1,458 every op reads code 0, `n` 0), mounted 199 of 1,000 places, and the render law failed at load; deep1k mounted 88. The same view lowered natively (`roc test`, an `expect` on `Template.ops_of(Template.lower(view, ...))`) has 7,312 ops and none with code 0. With the in-place growth of large blocks off (`hostRealloc`, `hostlib/alloc.zig:744`, `largeGrowInPlace` at `:614`; `H0_GROW = false` in the probe patch) the root template used all 7,312 ops, mounted 1,000 places and the law held (`ok 101`). So a realloc that grows a large block in place loses data [inferred: the exact fault in `largeGrowInPlace` is not found]. The largest example app is far below 1,450 ops, so no test sees it. It needs its own step (owner: `hostlib/alloc.zig`), with a test that grows a list past 64 KB through `roc_realloc`.

Finding: the probe's first version used `std.StringHashMap` (Wyhash), whose 128-bit multiply made the app import `__multi3`, which `platforms/web/www/runtime.js` does not give ("boink: no import __multi3"); any host code with a `u128` multiply has the same limit.

## 10. K0: where `computed` lives

Measured 2026-11-25 in a clean worktree at `8f4c319` (`.tmp/wt-k0`), roc nightly in `tools/roc/roc`. Probes and scripts: `.tmp/k0/`. `probes/*.roc` are type-check and run probes (`roc check`, then `roc build` and run). `mk_tpl.py` (O1) and `mk_o2.py` (O2) make the template variants from boink 0.14.0's output for `examples/todomvc_tpl/TodoMvc.boink`. `build.sh` builds them (`scripts/roc-build-app.sh`, `--opt=size`, release flavor; `release-ops` for the template copies). `run.sh` and `drive.mjs` are the C0 driver with the 12 TodoMVC steps. Copies of every variant: `variants/` (`T*` template, `k0_l3*` L3). Logs: `size.log`, `check.log`, `calls.jsonl`. No tracked file changed except this one.

Limit of the method: no engine runs a derive yet (that is K1). In each variant the derive is a root subscription op of kind `derive` (op 8, a handler with a Ctx). Its act is built and linked, but no host calls it. Its change report is `Ctx.edit!(ctx, "derive", label)`, a stand-in for the kind 11 report with the same size. So the byte numbers are the Roc side of each option. The engine side (K1, budget +400 B) is the same for O1 and O2.

### 10.1 Type checks on the current nightly

| Probe | What it checks | Result |
|---|---|---|
| `probes/o1.roc` (O1) | `init` without `left`; the derive adds it and writes only a change; a user record update `{ ..m, todos: ... }` keeps it; `==`; the derived JSON codec (keep, D4) | Type-checks and runs: `holes 0 2 0; changed [True, False, True]; m1 == m2 True`, `saved {"filter":"all","left":0,"todos":[true,true,true]}` |
| `probes/o1_dec.roc` (O1, keep load) | JSON without `left`, and with it, into a Model with `left ?: U64` | `Ok(99)` (missing; default 99), `Ok(7)` |
| `probes/o1_drop.roc` (O1, keep load after the derived field is gone) | JSON with `left` into a Model without it | `Ok(1)`: the extra field is ignored |
| `probes/o1_err.roc` (O1, errors) | User code reads `m.left`; a user handler writes `{ ..m, left: 3 }` | The read is a type error: "The left field is optional, but it is being accessed as if it is always present. ... Use .? to access it". The write type-checks, so boink must catch it (DERIVED WRITTEN) |
| `.tmp/k0/variants/T3` (O2) | The wrapper `{ user : Model, derived : { left : U64 } }` | Type-checks only after the user's `init!` moves out of the module. In place, the nested `Model` names the wrapper, and the user's own `init! : Str, Ctx(Model) => Model` fails: "This record is missing these fields: derived, user" |
| `probes/o3.roc` (O3) | An engine-held cache whose type names only `s`: `Cache(s) := [Cache({ next : s -> (Bool, Cache(s)), read : U64 -> Str })]`, with two derives of different types (`U64`, `List(Str)`) in one `List(Cache(Model))` | Type-checks and runs: `True 1 -> 2; False all,x -> all,x`. The value is captured in a closure, so the host needs no type for it |
| `probes/o4.roc` (O4) | A boxed value of the derive's own type: `{ run : s -> Box(k), read : Box(k) -> Str }`, two derives in one list | Type error: "The two elements in this list have incompatible types": `Derive(Model, U64)` and `Derive(Model, List(Str))`. A template holds all its ops in one list, so O4 fails with two derived types. When the box is a closure, O4 becomes O3 |

### 10.2 Wasm size (release, `--opt=size`)

Template TodoMVC (`release-ops`). `T0` is boink's output copied and built by `build.sh`; it has the same size as `boink build` of the app (92,908 B, `.tmp/k0/log-k0size-T0.txt`). "Δ" is against `T0`.

| Variant | What | Size (B) | Δ |
|---|---|---|---|
| T0 | Today: the two `left` holes call `left(model)`, read set all | 92,908 | 0 |
| T1f | O1: only `left ?: U64` added to `Model`, not used | 93,441 | +533 |
| T1 | O1, one derive: field, derive act, holes read `m.?left ?? crash "..."` (read set `left`) | 95,666 | +2,758 |
| T1z | T1 with `?? 0` in place of the `crash` (only possible for a known type) | 95,480 | +2,572 |
| T2 | O1, two derives (`ndone` for the `{#if}` of "Clear completed") | 97,321 | +4,413 (second: +1,655) |
| T3f | O2: only the wrapper and the `.user` lift of every hole, keys call and handler; the `init!` zoom | 92,695 | -213 |
| T3 | O2, one derive | 94,414 | +1,506 |
| T3b | O2, two derives | 95,951 | +3,043 (second: +1,537) |

L3 TodoMVC (`examples/todomvc/app.roc`, release). The `computed` node is the 4.1 sketch in the app (`computed(label, get, put, f)`). The user adds `left ?: U64` to `Model`, and the holes are in `Html.scope("/left", ...)`.

| Variant | Size (B) | Δ |
|---|---|---|
| L0 (today) | 110,648 | 0 |
| L1, one computed | 112,288 | +1,640 |
| L1b, two computed | 113,307 | +2,659 (second: +1,019) |

Where the bytes of O1 go [measured: T1f, T1z]: the optional field alone costs 533 B, the `crash` texts of the two readers 186 B, and the derive with its Ctx table and op path the rest. O2's wrapper lift costs nothing (-213 B). So O2 is 1,252 B smaller than O1 for the first derive and 118 B smaller for each next one.

### 10.3 Hole calls, L3 and template TodoMVC (12 steps of C0)

Measured with the check host (C0 driver, `run.sh k0c 8811 ...`, `calls.jsonl`; "calls" is the sum of `app.stats.calls` over the steps). No engine runs a derive, so O1 is computed from two measured builds. "Today" is the app. "No left wake" puts the two `left` holes on a read path that no write names, so they are called only at mount: these are the calls of the readers of a derived place whose value does not change (its render law breaks, as expected: the holes go stale). Then O1 adds 2 reader calls for each step where `left` changed and the readers were not called anyway, and 1 derive call for each step whose write meets its read set (todos). By hand from the step list: `left` is 1, 2, 3, 2, -, -, -, 0, 3, 2, 1, 1; the derive runs at steps 1 to 4 and 8 to 12 (9 calls; the 3 filter steps write only `filter`).

| App | Today: calls per step | Sum | No left wake: per step | Sum | O1 holes (no left wake + readers) | O1 derive calls | O1 Roc calls in all |
|---|---|---|---|---|---|---|---|
| L3 TodoMVC | 16 12 12 11 16 12 17 19 19 7 11 7 | 159 | 16 10 10 9 16 12 17 17 17 5 9 5 | 143 | 143 + 2 x 7 = 157 | 9 | 166 |
| Template TodoMVC (`T0`, `T0n`) | 15 15 15 11 6 10 14 19 19 7 11 7 | 149 | 15 15 15 9 4 8 12 17 17 5 9 5 | 131 | 131 + 2 x 5 = 141 (the readers are called at steps 1 to 3 anyway) | 9 | 150 |

| Fact | Value |
|---|---|
| Hole calls | L3: 159 -> 157. Template: 149 -> 141 (today the template's `left` holes read all, so they wake on the filter steps too) |
| Roc calls with the derive counted | L3: 159 -> 166; template: 149 -> 150. In this script `left` changes at 7 of the 9 steps that write todos, so the cut-off saves little |
| Passes over the todo list (`keep_if`, E4) | Today: one per `left` hole call (L3: 16 after the mount; template: 2 per step, 24 [inferred for steps 1 to 3, where both builds call them]). O1: one per derive call (9). The readers are O(1). With `?n=100` todos the work moves from readers to the derive [inferred] |
| O2, O3 | The same counts: each is a place read by path with the same cut-off [inferred] |

### 10.4 Options compared

| | O1: optional field boink adds to `Model` | O2: generated wrapper model | O3: engine cache, a closure | O4: host slot of a boxed value |
|---|---|---|---|---|
| Type-checks on the nightly | Yes (10.1) | Yes, but the user's `init!` in `<script module>` breaks unless boink moves or renames it | Yes, as a closure type (10.1) | No, with two derived types (10.1) |
| Bytes, first derive / each more (template TodoMVC) | +2,758 / +1,655 | +1,506 / +1,537 | Not built: needs a new `Template.Call` or `Template.Op` field and an engine slot (below) | Not possible |
| Bytes, L3 | +1,640 / +1,019 (user field) | No L3 form (no generator) | Not built | - |
| Hole calls | 10.3 (a model place: read by path, cut off by the compare) | Same as O1 (a model place, `derived.left`) | Same as O1 if its `next` gives the change flag [inferred] | - |
| What the user's types show | Their own `Model`, with the field they named in `{@derived}`, optional. Script code reads it with `m.?left`. Template holes read `{left}` (boink binds it) | The wrapper is the app's `Model`: the `init!` and `keep` signatures of `app.roc` (user code), tests that build a model, Roc errors there. That is a framework type in a user's signature (writes doc 10) | Nothing | - |
| Ctx and tasks | No change | Every handler with a Ctx, and `init!`, gets a `Ctx.zoom` per call (a record of 3 closures per call) [inferred: `packages/core/Ctx.roc:227`]. TodoMVC has no Ctx handler, so 10.2 does not show this cost | No change | - |
| Paths, `boink explain`, check host lines | `left`, as written | Every path gets `user.` (`user.todos`), or boink removes it again for display | New hole kind; the check host must call `next` again to check | - |
| keep (D4) | The JSON gets `left`. A load with or without it works, both ways (10.1). Adding or removing a `{@derived}` in dev keeps the model | The JSON shape changes when the first derive comes, unless boink always wraps, or its generated `keep` saves only `.user` | The cache is not in the model: nothing to keep, the derive runs at mount | - |
| devSwap (markup edit, no build) | A new `{@derived}` changes the `Model` type and adds code: a build (the keep path). A reader moved in markup: no build (its read bit is spec data) | The same | A new derive is code: a build | - |
| Render law, `TestHost` | `View.render` and `TestHost` run the derives first (K1 row). A reader before any derive crashes with a message that names the hole, so a missed derive is loud | The same | Needs a new `View` variant that carries an erased value, so each lift gets more code (4.1 "Carrier") | - |
| Engine and hosts | As K1: a root `Sub("derive", ...)`, no ABI change | As K1 | An engine slot per derive (a box held and freed by the host); a new call kind that gives `(Bool, Cache)`; reader holes that get the cache. In 3 ABIs: web `host.zig`, desktop C ABI, DVUI engine | Same as O3 |
| What fails, and what the user sees | `m.left` in script code: Roc's ".? to access it" message. A statement in a handler that writes it: boink DERIVED WRITTEN. A write through a helper: the check host's "derived written" line. `Model` is not a record type written in the script: boink DERIVED MODEL (new) | Roc errors about `{ user : ..., derived : ... }` in `app.roc` and in `<script module>` code | - | - |

### 10.5 Decision

| Point | Decision | Why |
|---|---|---|
| Templates | O1: boink adds `name ?: T` to the record type of `Model` in `<script>`, for each `{@derived name : T = e}` | It is the only option that keeps the user's own `Model` in every user signature (`app.roc`, `<script module>`, tests, `keep`). It needs no Ctx zoom and no ABI change, and the keep JSON stays compatible when a derive is added or removed. O2 is 1.25 KB smaller for the first derive, but it puts the wrapper into `app.roc`'s `init!` signature (the writes doc 10 rule), and it adds a zoom to each Ctx handler call. O3 type-checks, but it needs an ABI change in 3 hosts and a new `View` variant. O4 does not type-check |
| L3 | The user declares the place as an optional field (`left ?: U64`, with no change to `init!`) and calls `Html.computed(label, get, put, f)` (L1 form, +1,640 B). No framework type in their signatures: `get` and `put` are plain functions. The node is in the tree, not a free cell | L3 has no generator, so no boink-owned place exists without O3. O3 is the only field-free form, and it costs the ABI change above. This is the residual that 4.1.1 recorded |
| Size work for K3 | Emit one reader function per derived name (`boink_d_left = \|m\| m.?left ?? crash "..."`), so there is one crash text per name, not one per reader [inferred: about -90 B in T1] | 10.2: the crash texts cost 186 B for 2 readers |

### 10.6 Changes to K1 to K4

| Step | Change |
|---|---|
| K1 | No change to the carrier. Add: the report is a new `Ctx` method (`Ctx.say!` kind 11), because `say!` is not exported [source: `packages/core/Ctx.roc:282-283`]. The probes used `Ctx.edit!` as a stand-in. `View.render` and `TestHost` run the derives before any reader (a reader of a missing optional field crashes). Size gate as planned (+400 B, app with no derive) |
| K2 | API from the measured L1 form: `Html.computed : Str, (s -> Try(k, e)), (s, k -> s), (s -> k) -> View(s) where [k.is_eq : k, k -> Bool]` (get, put, compute), in place of the `Lens` form. The user's place is an optional field. Gate: L3 TodoMVC at most +1,700 B, calls as in 10.3 |
| K3 | boink writes `name ?: T` into the `Model` record type of `<script>`; holes bind `name` through one reader function (10.5); the derive act compares with `m.?name`. New error DERIVED MODEL: `Model` is not a record type written in `<script>`, so boink cannot add the field. DERIVED, DERIVED WRITTEN and DERIVED CYCLE stay. `boink explain` shows the derived place. Gate: template TodoMVC at most +2,800 B with one derive (T1: +2,758) |
| K4 | No change |

### 9.14 C4e result

Measured 2026-11-25 in clean worktrees at `6eb0d77`: before in `.tmp/wt-c4e-base` (HEAD), after in `.tmp/wt-c4e` (HEAD and the C4e files only). Scripts and logs: `.tmp/c4e/` (`measure.sh`, `calls.py`, `sums.py`, `gen.sh`, `desk.sh`, `mut.sh`, `mut2.sh`; `*-base.log`, `*-after.log`, `mut*.log`, `final-*.log`). Every build ran capped (16 GB, no swap) in the shared lock. The gates stay on: nothing is removed.

| Part | Change |
|---|---|
| DVUI apps | Labels (`Dvui.scope`, `.writes`) in `tests/dvui/apps/widgets3.roc`, `css.roc`, `extras.roc`, `rules.roc`, `scopes.roc` and `examples/dvui/uploads.roc`, `checks.roc`, `ticker.roc` (rows in a pair scope `exchanges\|shared`, the row's button and feed in `scope("@local", ...)`). In a `switch` branch the scopes use paths from the root (`/sel`): a branch has no scope around it. `tests/dvui/apps/cull.roc`, `flexgrid.roc`, `lists.roc`: the 9.12 probe (`.keeps_items()`, `scope("items")`, `.writes("wide")`) |
| Desktop | `tests/desktop/sched/apps/search.roc`: the labels of `examples/dvui/search.roc` (`Html.scope`). `platforms/desktop/host/src/script.rs`: `expect calls N`, the hole and keys calls of the last step that is not an `expect` |
| Scripts | `tests/desktop/sched/search.txt` lines 35 to 36 and 40 to 41: the 2 `expect running` placeholders of `6cc68e4` are now `expect calls` (below). New `expect calls` in `tests/dvui/scripts/css.txt` (swap: 2), `extras.txt` (email: 1), `widgets3.txt` (resize: 1) |
| Goldens | `tests/dvui/sched/{rules,checks,ticker,crash}.expected`: only hole counts changed. `tests/desktop/sched/search.expected`: only the 2 step texts changed; the task trace is equal (`diff` of the seed-0 output against the old golden: lines 73 and 90 only) |

Hole calls, sum over the events of each script (every event of every script equal or lower: `sums.py`, 12 engine runs, 90 walk runs, 13 sched goldens, the runner script):

| App (script) | Before | After | Calls per event, after (only where changed) |
|---|---|---|---|
| css (walk) | 10,056 | 10,014 | 2 2 1 1 1 1 1 1 1 10001 2 |
| extras (walk) | 1,009 | 742 | the table page 303 and the tab page 82 stay (list mounts) |
| widgets3 (walk; mount 5 -> 1) | 1,397 | 1,304 | 1 1 1 1 1 1 1 1 1 3 1 0 1 0 1 1226 2 2 2 2 1 5 2 16 2 1 20 8 |
| rules (sched) | 169 | 59 | 2 1 1 1 1 1 1 7 7 7 7 7 7 0 0 1 0 0 1 0 6 0 1 |
| checks (sched) | 24 | 20 | 4 1 4 1 1 4 4 1 |
| ticker (sched) | 32 | 23 | 1 6 9 5 2 |
| crash (sched, scopes.roc) | 13 | 12 | the jobs click 1 -> 0 |
| scopes, uploads (sched) | 18, 6 | equal | every write there reads what it writes (the log, the items) |
| cull, flexgrid (walk), lists (engine, walk, sched) | 11, 1, 89, 29 | equal | the gates already skip these lists; the labels are for C4f |
| every other script | as 9.11 | equal | - |
| desktop search (`BOINK_SCRIPT_CALLS=1`, seed 0, the mount 20 included) | 160 | 123 | the query input 15 -> 12, the second input 5 -> 2, its task's 2 writes 10 -> 4 |

| Measure | Result |
|---|---|
| Live Roc allocations at the end | 0 in every engine, walk, sched, real and runner script (`passed: ... live 0`) |
| Render law | holds after every event in every script |
| Check host (`CHECK`, every DVUI build) | no broken read set reported, also with the new labels |
| DVUI release host (stripped `libhost.a`) | 3,555,852 B before and after (no host file changed) |

Where the labels do not lower the calls (findings, no change made):

| Case | Calls | Why |
|---|---|---|
| rules: relay, spawn, flag, busy (2 times), compute | 7 (all) in the step's last refresh | The click is labelled, but each step ends with a write of a task that started at mount (`watch`, a `when!`) or ends in the same step. A task node at the root that starts at init keeps all (9.11: "at init, all"), so its scope does not narrow it. Needs an adapter change (the starter set of a mount-time task node), not a label. Corrected by C4h: the writes are those of the handlers' own tasks, which keep the label scope around the handler (`Handler.reply`), not its `.writes`; the buttons sat at the root, so all. A label fix (a `Dvui.scope` around each button), not an adapter change |
| Desktop `expect calls` | the sum of the step | `engine::stats()` gives only a running total of calls, so the desktop driver counts the whole step. The DVUI driver counts the last update. Line 41 of `tests/desktop/sched/search.txt` is therefore `expect calls 4` (2 task writes of 2 holes), where the DVUI script has `expect calls 2`. The line numbers and the trace are the same in both scripts. The same count as DVUI needs the calls of the last refresh from `platforms/desktop/engine/engine.zig` (`refreshed`) through `engine.rs`, which this step does not own |

| Gate (clean worktree `.tmp/wt-c4e`) | Result |
|---|---|
| dvui-check, dvui-smoke, dvui-test-engine, dvui-test-sched (seeds 0 to 20, speed and dev), dvui-test-real, dvui-test-walk -Ddvui (90 runs), dvui-test (search, seeds 0 to 20), `zig build test` | pass |
| dvui-test-fiber, dvui-test-net, dvui-release-smoke -Ddvui, dvui-test-window -Ddvui | pass |
| `scripts/desktop.sh sched` | pass: 13 scripts equal to their goldens at seed 0 and to the DVUI goldens, steps equal at seeds 1 to 20, search-real equal, ticker 202 hole calls (limit 233) |
| Desktop build (`scripts/desktop.sh host`) | pass |

| Mutant (`.tmp/c4e/mut*.log`) | Result |
|---|---|
| css, extras, widgets3 without their labels (HEAD apps) | `css.txt` fails at line 12 (5 calls, not 2), `extras.txt` at line 55 (9, not 1), `widgets3.txt` at line 10 (5, not 1) |
| rules, checks, ticker, scopes without their labels | each golden fails: rules (the tick click 7, not 2), checks (typing 5, not 4), ticker (typing 3, not 1), crash (the jobs click 1, not 0) |
| Desktop search without labels (the app at HEAD) | fails at line 36 (5 calls, not 2) |
| Desktop adapter: a task writes all (`boink_engine_act_writes` returns `ALL`, worktree only) | line 36 passes, line 41 fails (10 calls, not 4) |

## 11. K0b: computed with no Model field

Measured 2026-11-25 in a clean worktree at `f5a32e5` (`.tmp/wt-k0b`, removed after), roc nightly in `tools/roc/roc`. Probes and scripts: `experiments/k0b/` (untracked). Logs and copies of every variant (`variants/`): `.tmp/k0b/`. Every build ran capped (16 GB, no swap) in the shared lock. No tracked file changed except this one.

User rule (2026-11-25): a root-level Model field for each `computed` is allowed only if no other option keeps the four rules of section 4 (one model; a handler is `s -> s`; no framework type in a user's signature; no free-standing cells). It applies to templates (K0 chose O1) and to L3 (the user declares the field in K0's L3 form).

Limit of the method (as K0): no engine runs a derive yet. The byte numbers are the Roc side of each option, linked but not called by a host. The engine side is in 11.5 [inferred].

### 11.1 Options

| Option | Where the value lives | How it crosses the platform boundary |
|---|---|---|
| O1 (K0) | An optional field `left ?: U64` in the user's `Model` | In the model `Box(s)`, as today |
| O3a | A cache that the block of the derive keeps; `Template.Call` gets a field with the caches; a reader calls `read(j)` of its cache | The cache is `Cache(s) := [Cache({ next, read })]` (10.1 `probes/o3.roc`); it must be a `Box` of a closure at the boundary, so a new boxed type in `Template` and a new `Call` field on every call |
| O4 | A host slot of a `Box(k)` | Not possible: two derived types do not go in one op list (10.1 `probes/o4.roc`). A `Box` of a closure over `k` is O3 |
| O5 (new) | A table of closures over the value, which the block of the derive keeps. The derive gives the table; readers are functions in it | The table is a `Template(s)`: a list of ops whose boxed functions capture the value. The host already holds, calls and drops such lists (switch branches, `H.dropLowered`). Only the type of one op field changes |

O5 is O3 with the types that the ABI has now. A closure can capture a value of any type, and `Box((Call(s) -> a))` is an erased callable at the boundary (`abi.RocErasedCallable`, with an `on_drop`), so the host keeps a value whose type it does not know with no new glue type.

### 11.2 O5: the design

| Question | Design |
|---|---|
| Carrier in Roc (L3) | A new `View` variant `Derive((s, List(U64), U64 -> Try((View(s), View(s)), [Same])))`. The function runs the derive on the model: `Err(Same)` when the value is equal to the one it holds, else `Ok((child lowered with the new value, the next Derive that holds the new value))`. `View.computed : (s -> k), (k -> View(s)) -> View(s) where [k.is_eq ...]` builds it (`experiments/k0b/core/View.roc`) |
| The op | Code 16, derive. Its `branch` gives the table: `[]` (no change; no allocation), or op 0 the next derive (its `branch` holds the new value) and then the readers. `n` 0: the readers are the child part (L3), which the host mounts after the derive; `n` 1: the readers are holes elsewhere in the template (boink) |
| Call layout change | `Template.Op.branch : Box((Str -> Template(s)))` becomes `Box((Template.Call(s) -> Template(s)))`. A switch branch gets its key in `ev` of the `Call` (`packages/core/Template.roc:188-189`, `branch_box`). No new op field, no new `Call` field, no new `Template` field |
| Web | `hostlib/engine/engine.zig:263-265` (`branchTemplate`) passes a `CallArg` (`model`, `env`, `ev` = key, `block`) in place of `H.rocStr(key)`. `platforms/web/host/host.zig:43-77` checks the op fields as `Callable` already: no change. The glue `platforms/web/host/roc_platform_abi.zig` is made again |
| Desktop | The same engine change (the desktop engine is `hostlib/engine` with `platforms/desktop/engine/engine.zig` as `H`). Glue: `platforms/desktop/engine/roc_platform_abi.zig` and `platforms/desktop/host/src/roc_platform_abi.rs` (`scripts/desktop.sh:322-329`) |
| DVUI | The same engine change (`platforms/dvui/host/engine/engine.zig` uses `hostlib/engine`). Glue: `platforms/dvui/host/roc_platform_abi.zig`. DVUI needs the branch call change even with no `computed` (the frozen DVUI apps use switches) |
| Engine | A derive slot per op 16 in each block: the table (one `RocTemplate`, one reference), the read set (`b`), the place bit of the derive. Mount: call `branch` before the holes of the block. Reader hole with `n` = (derive + 1) x 256 + j: the engine calls `table.ops[j].text` (or `.keys`) with the normal `CallArg`. L3 child (`n` 0): compiled from the first table, its holes call `table.ops[1 + op index]`. Refresh: at the start of `refreshAll`, in source order, a derive whose read set meets the write calls `table.ops[0].branch`; `[]` keeps the table; a new table replaces it (`H.dropLowered(old)`) and its place bit joins the write, so only its readers wake. A new L3 child table with other op codes or static texts remounts the child (as a switch) |
| How holes read the value | Template: boink emits one function per derive that gives the readers as closures over the value (`boink_dtexts_left(j, left, m, env)`); a reader can also read the model. L3: the child is a function of the value (`\|n\| Html.text_of(\|_\| n.to_str())`); holes capture `n` as plain Roc values. The child of `computed` is in a label scope of the derive's place only, so its holes wake when the value changed; a hole that also reads the model says so with a scope inside |
| Equality cut-off | In the derive: `old == Ok(v)` gives `[]`. Then the cell compare of each reader, as today |
| Memory and refcounts | The host owns one reference to each table. A call borrows the function and gives one model reference (as `holeArg`, `engine.zig:688-691`). The next derive and the readers capture the value, so it is shared by refcount. Replace and block free: `H.dropLowered` decrefs the op list; each op's `on_drop` decrefs the captured value. "live 0" at exit holds when the engine drops the tables of freed blocks (`freeBlock`, `engine.zig:516`) |
| keep (D4, `Ctx.Keep`) | The value is not in the model: the keep JSON does not change when a derive is added or removed; after a load or a dev reload the derive runs at mount. Nothing to save |
| devSwap (markup edit, no build) | Reader marks (`n`) and read sets are spec data. A new `{@derived}`, or a new reader of it, is code: a build (as O1) |
| Render law, static render, `TestHost` | `View.render` runs the derive from nothing and renders its child (pure; `experiments/k0b/core/View.roc`, `render_at`). The check host compares the DOM with it, so a stale table is a law failure |
| Check host | After each refresh, call `ops[0].branch` of each table with the model: a table that is not `[]` is a "derived" line (the derive missed a write). A handler cannot write a derived value: it has no place in the model, so "DERIVED WRITTEN" is gone |
| A derive in an item (K5) | Each item block has its own table, so a derive per item needs no field in the item record. O1 would need a field in the item type |
| What a handler sees | No derived value: it is not in the model. A handler that needs it calls the function itself (E4 once) |

### 11.3 Type checks and runs

| Probe | What it checks | Result |
|---|---|---|
| `experiments/k0b/probes/o5.roc` | A small copy of `Template`, `View`, `Lift`: (1) template mode, two derives of different types (`U64`, `List(Str)`) in one op list, tables of readers; (2) L3 mode, `computed(f, \|v\| child)` under a lens (`lift`), its lowered table, its static render; (3) a host loop: mount, a filter write (no change: `[]`), a todos write (new table) | Type-checks, builds and runs (`.tmp/k0b/probe-o5.log`): `template: mount 1\| item left (all); all,x`, `filter False ...; True active,x`, `todos True 2\| items left (active); False active,x`; `l3 render: <main>T<footer><span>left: 1 of 2 (all)</span>...`; `l3 table: 4 ops, 1 of 2 (all); title write False; todos write True 2 of 2 (active)`. An unchanged value gives `False` (the empty table) and the old readers stay; a changed one gives new readers |
| `experiments/k0b/core/*.roc` (the core patch: `Template`, `View`, `Lift`, `TestHost`) | The real core with the `branch` type change, op 16, `View.Derive`, `View.computed`, its lift, render and `TestHost` mount | Builds in every O5 row of 11.4 (`roc build`, release, `--opt=size`; `.tmp/k0b/log-k0b-*.txt`). Not run: no engine handles op 16 yet |

### 11.4 Wasm size (release, `--opt=size`)

Template TodoMVC (`release-ops`). `T0` is boink 0.14.1's output at HEAD (93,975 B, the same as `boink build` of the app, `log-k0b-base-tpl.txt`). The O1 rows are K0's `mk_tpl.py` again at HEAD (`experiments/k0b/mk_o1.py`); the O5 rows are `experiments/k0b/mk_o5.py`, built with the core patch. "Δ" is against `T0`.

| Variant | What | Size (B) | Δ |
|---|---|---|---|
| T0 | Today: the two `left` holes call `left(model)` | 93,975 | 0 |
| T1 | O1, one derive (K0: +2,758) | 96,734 | +2,759 |
| T2 | O1, two derives | 98,389 | +4,414 (second: +1,655) |
| T5a | O5 core patch only (`branch` takes a `Call`; op 16; `View.Derive`), no derive | 93,979 | +4 |
| T5 | O5, one derive: op 16, its table function, the two readers in it | 96,042 | +2,067 |
| T5b | O5, two derives | 97,695 | +3,720 (second: +1,653) |

L3 TodoMVC (`examples/todomvc/app.roc`, release). O1: K0's variants (the user's `left ?: U64` field and K0's `computed(label, get, put, f)`); they apply to HEAD unchanged. O5: `View.computed(left, \|n\| span)` with holes that capture `n` (`experiments/k0b/mk_l3.py`).

| Variant | What | Size (B) | Δ |
|---|---|---|---|
| L0 | Today | 111,718 | 0 |
| L1 | O1, one computed (K0: +1,640) | 113,360 | +1,642 |
| L1b | O1, two computed | 114,379 | +2,661 (second: +1,019) |
| L5a | O5 core patch only, no computed | 112,422 | +704 |
| L5 | O5, one computed (the todo count) | 114,548 | +2,830 (+2,126 over L5a) |
| L5b | O5, two computed (and the "Clear completed" show) | 115,687 | +3,969 (second: +1,139) |

| Fact | Value |
|---|---|
| Templates | O5 is 692 B smaller than O1 for the first derive: no optional field (533 B in K0, T1f) and no `crash` text per reader (186 B). Each next derive costs the same in both (+1,653 against +1,655) |
| The ABI change | +4 B in a template app (T5a): the `branch` type change costs nothing that is measurable |
| L3 apps with no `computed` | +704 B (L5a): the `Derive` variant in `Lift.lift`, `View.render_at` and the lowering. Every L3 app pays it. O1 has no core change for L3 (its node is a `Sub` with an act) |
| L3, first computed | O5 +2,126 over L5a against O1 +1,642. The table function lowers the child from inside a closure, so a second copy of `lower_node` is likely made, as for a switch branch (`packages/core/Template.roc:94-96`, "LLVM inlines the first level of a recursive function") [inferred]. An app with a switch pays that copy already. Next computed: +1,139 against +1,019 |


### 11.5 Engine side [inferred]

No engine handles op 16 in this probe, so the host side is not measured. The engine work for O5 is larger than for O1, where a derive is a subscription op that runs an act (K1 budget +400 B, an app with no derive).

| Engine part | O1 | O5 |
|---|---|---|
| Run the derive at mount and at the start of a refresh | Yes | Yes |
| Add the place bit after a change | Yes | Yes |
| A table per derive in each block; drop it on replace and on block free | - | Yes |
| A reader hole takes its function from the table (`n` mark) | - | Yes |
| L3 child: compile the child from the first table, call its holes from the current table, remount when the op codes or static texts change | - | Yes |
| The branch call with a `CallArg` (`engine.zig:263-265`) | - | Yes (a few bytes) |
| Estimate, web release host [inferred] | +400 B (budget) | +700 to +1,100 B, the L3 child part about +300 to +500 B of it |

The engine is in the host, so every app pays it, with or without a derive. K1 measures it and sets the gate.


### 11.6 Hole calls (12 steps of C0)

Measured again at HEAD with the check host (`experiments/k0b/calls.sh`: the check builds, then K0's driver `.tmp/k0/drive.mjs` through `experiments/k0b/run.sh`; `.tmp/k0b/calls.jsonl`). The numbers are equal to K0's (10.3) on every step:

| App | Today: calls per step | Sum | No `left` wake: per step | Sum |
|---|---|---|---|---|
| L3 TodoMVC | 16 12 12 11 16 12 17 19 19 7 11 7 | 159 | 16 10 10 9 16 12 17 17 17 5 9 5 | 143 |
| Template TodoMVC (`T0`, `T0n`) | 15 15 15 11 6 10 14 19 19 7 11 7 | 149 | 15 15 15 9 4 8 12 17 17 5 9 5 | 131 |

| Option | Hole calls | Derive calls | Roc calls in all |
|---|---|---|---|
| O1 (10.3) | L3 157, template 141 | 9 | L3 166, template 150 |
| O5 | The same: the readers wake on the derive's place bit only when the value changed, and the derive runs when its read set meets the write, as in O1 [inferred: the same wake rule; no engine runs op 16 yet] | 9 | L3 166, template 150 |

| Difference at run time | O1 | O5 |
|---|---|---|
| A change of the value | A record update `{ ..m, left: v }` (in place when the model is unique) | A new table: one op list of 1 + readers ops and one closure per op [inferred: 3 ops and 3 closures for `left`] |
| No change | No allocation | No allocation (`[]`) |
| A reader call | `m.?left` and a `match` | The closure reads the captured value: no match, no `crash` text |
| L3 child with static text that uses the value | - | A remount of the child (its template changes); holes (`text_of`) keep the nodes |


### 11.7 Rule check

| Option | 1. One model | 2. A handler is `s -> s` | 3. No framework type in a user's signature | 4. No free-standing cells | Field |
|---|---|---|---|---|---|
| O1 | Keeps: the field is in the one model (a cache in it) | Keeps | Keeps: the user's own `Model`, with an optional field boink adds (templates) or the user declares (L3) | Keeps | Yes: the user rule excludes it while a field-free option keeps the rules |
| O2 (K0) | Keeps | Keeps | Breaks: the wrapper type is the app's `Model` in `init!` and `keep` (10.4) | Keeps | No, a wrapper |
| O3a | Keeps: the cache is a pure function of the model, kept by a node; nothing writes it | Keeps: a derive is not a handler and writes nothing | Keeps: the `Cache` type is in `Template` only | Keeps: no handle, no name, the block's lifetime | No |
| O4 | - | - | - | - | Does not type-check (10.1) |
| O5 | Keeps: the value is a cache of a pure function of the model, kept by a node of the view (as a hole keeps its last string). It is never written, and a remount or reload makes it again with the same value | Keeps: handlers do not change; a derive has no `Ctx`, starts nothing and writes nothing | Keeps. Templates: the user writes `{@derived left : U64 = e}` and nothing in `Model`. L3: `View.computed(f, \|left\| child)`; the user's code sees a plain `k`, no `Lens`, no handle type | Keeps: the value has no name outside the child, no handle, no lens, no subscription; it lives and dies with its block | No |

### 11.8 Decision

| Point | Decision | Why |
|---|---|---|
| Templates | O5 (flat table, op 16 with `n` 1). boink adds nothing to `Model`. For each `{@derived name : T = e}` it emits one derive function that gives the table of readers, and marks each reader hole with (derive, reader). This replaces K0's O1 | It keeps the four rules (11.7) with no field, so the user rule excludes O1. It is 692 B smaller than O1 on the Roc side for the first derive (11.4). No optional field, so no `.?` reads, no `crash` texts, and the errors DERIVED WRITTEN and DERIVED MODEL go: a handler cannot write a value that is not in the model, and `Model` may be any type. The keep JSON never changes. A derive per item (K5) needs no item field |
| L3 | O5 (child form): `View.computed : (s -> k), (k -> View(s)) -> View(s) where [k.is_eq : k, k -> Bool]` (and `Html.computed`, the same). The user declares no field and gives no lens or get and put. The value is visible in the child only | O5 keeps the four rules, so the user rule excludes O1 (the user-declared field). Cost (11.4): +704 B in every L3 app with no `computed`, and +2,126 B for the first computed against O1's +1,642 B. K2 works on that size (one shared `lower_node` copy, a cheaper lift of `Derive`) |
| O1 | Not kept, for templates or L3 | A field-free option (O5) keeps every rule |
| O3a | Not chosen | It keeps the rules too, but it adds a `Call` field on every call in every host and a new boxed type in `Template`. O5 is the same idea with the types that the ABI has |
| O4 | Not possible | A `Box(k)` does not type-check with two derived types (10.1). A box of a closure is O3 or O5 |
| Open for the user | The engine side of O5 is larger than K1's budget of +400 B (11.5). Accept a K1 gate near +1,100 B on the web release host, or put the derive engine under a flavor axis | - |

Changes to K1 to K4 (they replace 10.6):

| Step | Change |
|---|---|
| K1 | The ABI change: `Template.Op.branch : Box((Template.Call(s) -> Template(s)))` (a switch gets its key in `ev`); glue again for web, desktop (Zig and Rust) and DVUI. Engine: op 16, the derive slot and its table, reader holes with the `n` mark, the place bit, the drop on replace and on block free, the "derived" line of the check host. `View.render` and `TestHost` run `Derive` from nothing. Gates: the engine size (11.5, the user's choice), live 0, render law on the probe apps |
| K2 | `View.computed` and `Html.computed` (the child form). The child is in a label scope of the derive's place. Engine: the L3 child, compiled once from the first table; a remount when the shape changes. Gate: L3 TodoMVC with one computed at most +2,900 B (L5: +2,830) before size work; then the K2 size work |
| K3 | boink: `{@derived name : T = e}` emits the derive function and its reader table (`experiments/k0b/mk_o5.py` is the shape); reader holes get the (derive, reader) mark and the place bit. No change to `Model`. DERIVED (a name that is a field of `Model`, or no type) and DERIVED CYCLE stay; DERIVED WRITTEN and DERIVED MODEL are not needed. A derived list can feed `{#each}`: its keys hole and its item holes are readers too. Gate: template TodoMVC at most +2,100 B with one derive (T5: +2,067) |
| K4 | No change |

## 12. H1 and H3 design

Design only (2026-11-25), read against the tree at `f525d6c`. No source changed. Model: `experiments/h3-design/model.py` (it extends `experiments/h0-places/analyze.py`; its `today` model gives the measured 99,699 and 99,751 calls of 9.13 again). Output: `.tmp/h3/model.jsonl`. Line numbers are of `f525d6c`; A4 to A10 move them.

### 12.1 Summary

| Item | Decision |
|---|---|
| H1 | The write half of H-lite only: an uncapped path table and write sets as `u32` set ids in today's `u64`. No write is "all" because of a table limit |
| H1b (the read half of H-lite: root fields first, nearest kept prefix) | Not built. H3 replaces the global read bits, so H1b would be removed one step later. Kept here only as a fallback (12.9) |
| H3 | Region bits, where a region is a "read page": 63 local read bits, filled in compile order, for any template. A hole or slot keeps its page number and a local mask. The engine makes the mask of a page from the write set at the first test in a refresh, and keeps it in the page |
| Region name | Not (template, innermost label scope). A page has no name: it is the next free page at compile time. Reason: 12.4 |
| Where | `hostlib/engine/compile.zig` at load (and at a late compile). Nothing in boink, nothing in the hosts |
| ABI | None. A write set stays an opaque `u64` (0 nothing, `ALL` all, else a set id + 1) on web, desktop (C ABI and Rust) and DVUI |
| Result on H0 | 0 extra hole calls on wide1k, deep1k and wide10k (model) |

### 12.2 Data layout

```
 compile time (compile.zig)                         run time (engine.zig)
 --------------------------                         ---------------------
 PATHS  [id] -> "c7.f3"        (H1, uncapped)       DEPS    = write set id (or ALL, 0)
 WSETS  [set] -> {off, len}    (H1)                 WPATHS  = handler write set id (or 0)
 WIDS   [..] -> path id        (H1, flat)           EDITS   = edit set id (or 0)
 PAGES  [pg] -> Page           (H3)                        |
 PIDS   [..] -> path id        (H3, flat)           pageMask(h.page) --> u64 local read bits
                                                           |
 Hole { deps: u64 local, page: u16 }  ------------> h.deps & pageMask(h.page) == 0 : skip
 Slot { deps, keys_deps: u64 local, page: u16 }
 Handler { deps, reply, edits: write set ids }
```

| Table | Type | Content | Today |
|---|---|---|---|
| `PATHS` | `ArrayList([]u8)` | Every path, read or write, once. Id = index (`u32`) | `PATH: [63][]u8`, `compile.zig:489` |
| `WSETS`, `WIDS` | `ArrayList(struct { off: u32, len: u32 })`, `ArrayList(u32)` | A write set: its path ids. Not shared: each set made at compile time is a new id (no search) | A `u64` of path bits |
| `PAGES`, `PIDS` | `ArrayList(Page)`, `ArrayList(u32)` | A page: up to 63 read path ids, its local bits 0 to 62. Only the last page takes new paths, so `PIDS` is flat | `BIT: [63]u8`, `NREAD`, `compile.zig:491-495` |

`Page` (H3, about 56 B):

| Field | Type | Use |
|---|---|---|
| `off`, `n` | `u32`, `u8` | Its read paths: `PIDS[off..off+n]` |
| `seen` | `u8` | `n` when the masks were made (the last page can grow during a refresh: a late branch) |
| `wset`, `wpaths` | `u64`, `u64` | `DEPS` and `WPATHS` when the masks were made: the cache key |
| `mask` | `u64` | Local bits that `DEPS` wakes, with bit 63 when `DEPS` is not 0 |
| `kmask` | `u64` | Local bits that wake the keys of a stored each (`keysMask`, W6) |
| `eset`, `emask` | `u64`, `u64` | `EDITS` (when not 0) and its local bits |

Bit 63 of a page: the "always" bit. Every mask of a write that is not 0 has it, as today (`compile.zig:537`). A hole with no labels has `ALL`, so it wakes on every write. A labelled hole gets bit 63 only when its own read set is larger than 63 paths (12.3), which no app has.

### 12.3 How the compiler fills the tables

| Function (today) | H1 | H3 |
|---|---|---|
| `pathSet(s, read)` (`compile.zig:507`) | Find or add `s` in `PATHS` (linear search). A write: add its id to `c.acc` and give bit 0 (a mark, not a bit). A read: as today | A read: find the id in the last page (at most 63 compares), else add it. A full page: set `c.spill` and give bit 63 |
| `setOf`, `underScope`, `labelsSet`, `editsSet`, `pathsOf`, `sideSets` (`:579-680`) | No change: they still OR `u64` results. `ALL` stays `ALL` | No change |
| A write set at its site (handler `deps`, `reply`, `edits`, sub `deps`, `:1058`, `:1151`, `:1167`) | `writeSet(m)`: `m == ALL` gives `ALL`; an empty `c.acc` gives 0; else a new set of `c.acc` (id + 1). `c.acc` is cleared before each set | No change |
| `h.deps \|= ...` (`:1167`, the acts of one event) | `joinSets(a, b)`: `ALL` if one is `ALL`; the other if one is 0; else a new set with both lists | No change |
| A read set at its site (holes `:976`, `:980`, `:1121`, `:1136`; slots `:1004`, `:1029-1045`) | No change | `readSet`: compute; if `c.spill`, open a new page and compute again (one time). The hole or slot keeps `page = PAGES.len - 1`. A slot computes `deps` and `keys_deps` in one `readSet`, so both are in one page |

The second computation is safe: the set functions only add paths (the paths of the first try stay in the old page, unused). A read set of more than 63 paths spills again and keeps bit 63: wider, never wrong.

The page does not depend on the template. A child template compiled in the middle of its parent (`compile.zig:758`) takes the last page; when the parent goes on, it takes the last page too. So templates compiled one after the other share pages, and an item template shares the page of the text around it.

### 12.4 Why pages, not (template, innermost label scope)

Model of H0 (`model.py`, `scopes` against `pages`):

| Shape | Regions: scopes | Regions: pages | Compares per write (both) | Tables: scopes, 5.1 estimate | Tables: scopes, flat | Tables: pages |
|---|---|---|---|---|---|---|
| wide1k | 1,002 | 16 | 1,002 | 280,560 B | 60,120 B | 4,904 B |
| deep1k | 1,002 | 16 | 1,002 | 280,560 B | 60,120 B | 4,904 B |
| wide10k | 10,002 | 159 | 10,002 | 2,800,560 B | 600,120 B | 48,912 B |

| Point | Scopes | Pages |
|---|---|---|
| Exact | Only while a label scope has 63 read paths or fewer (a template without label scopes and 70 fields is not) | For every read set of 63 paths or fewer |
| Compile | Needs a region per label scope change and a return to the outer region at its end (a stack) | One counter. No change at the scope code (`compile.zig:905-948`) |
| Cache per region | 1 per label scope: 12 to 60 times more cache tests per refresh | 1 per 63 read paths |
| Work per write | The same overlap compares: each read path one time per write | The same |

### 12.5 How the engine tests a hole

| Site (today) | Today | H3 |
|---|---|---|
| `runHole` (`engine.zig:830`) | `h.deps & DEPS == 0` | `h.deps & pageMask(h.page) == 0` |
| `refreshSlot`, show and switch (`:987`) | `sl.deps & DEPS` | `sl.deps & pageMask(sl.page)` |
| `watchChanged` (`:1125`) | `sl.deps & DEPS` | `sl.deps & pageMask(sl.page)` |
| `reconcile` keys (`:1177`, `:1183`) | `sl.keys_deps & keysDeps(sl)`, `& DEPS` | `keysDeps(sl)` gives `kmask` or `mask` of `sl.page` |
| `editsApply`, `nestsEdits` (`:1397`, `:1405`) | `sl.keys_deps & EDITS` | `sl.keys_deps & editMask(sl.page)`; `EDITS == 0` gives 0 with no cache test |
| `DEPS`, `KDEPS`, `EDITS` (`:1097`, `:1110`, `:1350`) | Read bits | `DEPS`, `EDITS`: write set ids. `KDEPS` goes (the page has `kmask`) |
| `runActs` (`:1302`, `:1316`), the hosts (web `host.zig:1087`, desktop `engine.zig:567`, DVUI `engine.zig:349`) | `DEPS = writeMask(set)` | No change in the text: `writeMask` now only gives the set back (0, `ALL` or the id). So no host file changes |
| `refreshAll` (`:1650`) | `KDEPS = keysMask(WPATHS)` | Removed (the page does it) |

`pageMask(p)` (about 20 lines, in `compile.zig` beside `maskOf`):

```
if DEPS == ALL: return ALL          (revive, a reply without sets, a task: as today)
if DEPS == 0:   return 0
pg = PAGES[p]
if pg.wset != DEPS or pg.wpaths != WPATHS or pg.seen != pg.n:
    pg.mask  = OVERFLOW | bits of PIDS[pg] that a path of set DEPS overlaps
    pg.kmask = (WPATHS == 0) ? pg.mask : the same less keepsList (W6, today's maskOf(.., true))
    pg.wset, pg.wpaths, pg.seen = DEPS, WPATHS, pg.n
return pg.mask
```

The key is the set id and `n`, not the refresh `EPOCH`: a set id never changes its paths, and a page only grows. So a test that sets `DEPS` and calls `refreshBlock` with no `refreshAll` (`engine_anim_test.zig:241`) is correct too. Every refresh has a new write, so the cache works inside one refresh only; that is the purpose (1,011 holes, 16 page masks).

### 12.6 How it composes

| With | Effect |
|---|---|
| H1 write sets | H3 keeps them as they are. A write set holds paths, so the masks made at refresh time also wake read paths that came after the handler (W1, W2) |
| Labels, label scopes, pair scopes `@local`/`@shared` | No change: they make paths (`underScope`, `compile.zig:656`); the page only gives them bits |
| `each`, keyed items | An item template is compiled one time; all its items share its pages and the page masks. The hot item, the fan and the item label rule (W6) are unchanged |
| `switch` branches, late templates | A new branch takes the last page or new pages. A page that grew has `seen != n`, so its masks are made again |
| `devSwap` (`engine.zig:1999`) | After `freeAllTemplates` no hole points into a page: `Compiler.dropPages()` clears `PAGES` and `PIDS`. `PATHS` and write sets stay: a pending reply keeps its set id |
| Edit reports (kind 10) | `EDITS` is the edit set id or 0. `reconcile` puts 0 for the inner eaches and back after (`engine.zig:1156-1158`): the value is the only switch. The page caches `emask` for the one id of this refresh. The "suspension depth" of 5.1 is not needed |
| Check host read-set check (`verify`, `engine.zig:1816`) | No change in logic. The `.items` message (`:1779`) lists the paths of set `WPATHS` (its ids) in place of `@ctz` over bits. A wrong page mask makes a skipped hole stale, and `verify` reports it: this is the main gate |
| Render law | No change: exact masks only remove calls whose value is the same; a false skip fails the law and `verify` |
| K1 (derive place bit, 11.2) | The `\|` of the derive's place into the write becomes `joinSets` (H1). If K1 lands first, H1 changes that line |
| Gates (DVUI) | No change: they act after the read set test |
| Stats (`engine.zig:381-383`) | `writeMask(x) == ALL` still means "all" |
| V1 (arm sets, BOINK_RUN_WRITES 3.3) | The `\|` of arm sets in `runActs` becomes `joinSets` with a per-handler memo keyed by (act, arm bits); one arm and an empty base use the arm's set id with no join. As built (V1, BOINK_RUN_WRITES 14): `joinArms` makes one set of the entries that ran, and `record` returns an equal set already kept, so no per-handler memo |

### 12.7 Size and memory (web release host)

Code [inferred: from the W6 and W7 size work on the same functions; measure at each step]:

| Step | Added | Removed | Net per app |
|---|---|---|---|
| H1 | `ArrayList` paths and sets, `writeSet`, `joinSets`, set loops in `maskOf`, `hasItems`, `pathAt` users | The fixed arrays and the `OVERFLOW` write case | +200 to +300 B (row budget +300 B); measured +446 to +454 B (row H1) |
| H3 | `Page`, `readSet` and the spill retry, `pageMask`, `editMask`, `dropPages`, the page field | `KDEPS`, `keysMask` call in `refreshAll`, global `BIT`/`NREAD` | +400 to +700 B (row budget +800 B net of H1) |

Memory at load, model counts (H3 after H1):

| Shape | Paths (`PATHS`, about 14 B each + allocator round) | Write sets (8 B + 4 B per path) | Pages | Holes, slots | Total [inferred] |
|---|---|---|---|---|---|
| Example apps (30 paths or fewer) | under 1 KB | under 1 KB | 1 page, 56 + 120 B | `page: u16` in the padding of `Hole` (wasm32 layout) [inferred; a unit test prints `@sizeOf`] | about 2 KB |
| wide1k, deep1k | 1,053 paths, about 25 KB | 1,051 sets, about 13 KB | 16 pages, 4,904 B | 0 | about 43 KB |
| wide10k | about 250 KB | about 130 KB | 159 pages, 48,912 B | 0 | about 430 KB |

The 5.1 estimate (0.3 MB and 2.8 MB) is for regions per label scope with fixed tables; pages need about 7 times less.

### 12.8 Hole calls per H0 shape (model, 100 writes)

| Shape | Ideal | Today | H1 (writes only) | H1 + bit 63 only on overlap | H-lite (H1 + H1b) | H3 pages |
|---|---|---|---|---|---|---|
| wide1k | 385 | 99,699 | 93,940 | 75,160 | 1,694 (77 % extra) | 385 (0 extra) |
| deep1k | 1,585 | 99,751 | 94,041 | 76,200 | 8,162 (81 %) | 1,585 (0) |
| wide10k | 385 | 1,000,035 | 993,915 | 844,830 | 657,215 (99.9 %) | 385 (0) |

H1 alone removes only the "write of all" (wide1k: 940 to 959 calls per write instead of 1,011). This is expected: H1 is the base that H3 needs. The win is in H3.

Work per write in H3: one overlap compare per read path in the visited pages (wide1k 1,002, wide10k 10,002), and one cache test per hole. Today each hole has one `AND`; the engine already visits all 1,011 holes.

### 12.9 Steps and gates

| Step | Work | Gate (fails without the change) |
|---|---|---|
| H1.1 [E] | `PATHS` uncapped; `writeSet`, `joinSets`; `writeMask` gives the set back after it makes the read mask as today (63 global read bits still); `hasItems`, `verify` message over set ids; `freePaths` frees all | New unit test in `compile_html_test.zig`: a template with 70 write paths; `writeMask` of path 70 is not `ALL` and wakes only its reader (today: `ALL`). Mutant: `pathSet` returns `OVERFLOW` past 63 again: the test fails. **Done** (2026-11-26, row H1) |
| H1.2 | Measure | Calls on every example identical (`scripts/boink-ops-diff.sh`, `scripts/l3-sets.sh`, e2e hole counts, DVUI `expect calls`, desktop `SCHED_CALLS`); H0 wide1k and deep1k give 93,940 and 94,041 (H0 README, clean worktree, never wide10k); sizes at most +300 B; allocs (load can add a few `ArrayList` growths: state them); web; desktop; DVUI; render law. **Done** (2026-11-26): H0 93,940 and 94,041, law `ok 101`; example calls identical; sizes +446 to +454 B, accepted over the +300 B estimate (row H1) |
| H2 | boink, as row H2 (no engine change: H1 takes any number of paths) | As row H2 |
| H3.1 [E] | `PAGES`, `PIDS`, `readSet` with the spill retry, `page` in `Hole` and `Slot`, `pageMask`, `editMask`, `dropPages` in `devSwap`; `DEPS` is a set id; `KDEPS` goes | Unit tests (each fails on H1.2): (a) 70 holes with one read path each in one template: a write of path 70 calls 1 hole (H1: the 7 holes past 63 read bits share bit 63, so 7 calls); (b) a hole whose read set does not fit in the rest of a page: it goes to a new page and is exact (mutant: no retry); (c) a late `switch` branch whose read path lands in the last page after a set was made: the reply wakes it (mutant: no `seen` key); (d) `devSwap` then a write: calls exact (`engine_dev_test.zig`); (e) nested eaches, outer stored list with edit reports, the outer each and the inner each in different pages: the reports apply to the outer list only (mutant: `editMask` ignores `EDITS == 0`); (f) `@sizeOf(Hole)` equal to H1.2 on wasm32 |
| H3.2 | Measure | H0 wide1k 385 and deep1k 1,585 calls (0 extra), law `ok 101`, check host with `verify` on; calls on every example equal or lower; sizes at most +800 B net of H1; 78-app release wasm compare (`-Dboink-release`, `--opt=speed`, as 9.7); allocs; web; desktop; DVUI |
| H3.3 | Docs | `docs/BOINK_WRITES.md` (read bits: pages), `hostlib/engine/README.md`, this section's numbers measured |

Fallback H1b (only if H3 cannot be built): in `pathSet`, a read path with no free global bit gets the bit of its longest kept prefix; root fields are kept first. In compile order that needs a reserve of bits for root fields not seen yet; the model's 1,694 and 8,162 assume all root fields first, which load-time compile cannot know. Not built while H3 is planned.

### 12.10 Risks

| Risk | Effect | Mitigation |
|---|---|---|
| Linear search in `PATHS` at load | O(N^2) compares: about 0.55 M for wide1k, 55 M for wide10k | Measure the load time of wide1k in H1.2. If too slow: a small open hash with 32-bit FNV (no `u128` multiply, so no `__multi3`, H0b) |
| A code path that reads `DEPS` as bits | A wrong skip | The sites are in 12.5; a search for `DEPS` and `deps &` in `hostlib/engine` and `platforms/*/engine` at H3.1; `verify` on the check host catches the rest |
| A host or Rust code that makes a write set from bits | A set id read as bits | Today only `ALL` and 0 are made outside the engine (`platforms/desktop/host/src/engine.rs:229`, `ALL_WRITES`); keep that rule in the H1 docs |
| K1 adds a `\|` of write sets before H1 | A wrong set | `joinSets` in H1; review K1's diff at H1.1 |
| Allocation counts at load | `alloc_limits.txt` lines change | Lists sized once per compile where possible; state the new lines |
| A read set of more than 63 paths | Bit 63: it wakes on every write | Wider, not wrong; no app has it (boink folds at 64 per file) |
| Lower calls change test counts | e2e `expect` lines lower | A lower count is the expected result; each changed line explained |

## 13. L0 result

Date 2026-11-26, roc `nightly-2026-11-15-f25da45`. Test case: the L3 TodoMVC Model (`examples/todomvc/app.roc:19-21`).

### 13.1 Probe files

| File | What it is |
|---|---|
| `experiments/l3-check/scan/tree.zig` | (a): 160 lines. It imports `zig/boink/src/parse.zig` (`scanScript`, `recordFields`) and walks the Model type text. Build line: the `build-exe` line of `scripts/dev-desktop.sh:56` with `--dep parse -Mparse=zig/boink/src/parse.zig`. Binary: `.tmp/l3-check/tree` |
| `experiments/l3-check/scan/extra.roc` | (a): shapes that TodoMVC does not have (scan only, not built) |
| `experiments/l3-check/glue/pf/main.roc`, `pf/Host.roc` | (b): the throwaway platform. `Host.roc` has the Model type lines, copied by hand from the app, and `dump! : Model => {}` |
| `experiments/l3-check/glue/Tree.roc` | (b): the glue spec, 61 lines. It walks `TypeRepr` from the argument of each hosted function |
| `experiments/l3-check/glue/run.sh` | (b): the glue run, cold (`--no-cache`) and warm |

### 13.2 The tree

Both give the same path set for TodoMVC. (a) keeps the source order; (b) gives the layout order (largest first, then by name).

| (a) script scan | (b) glue |
|---|---|
| `todos : List(Todo)` | `next_id : U64` |
| `todos[] : {...}` | `draft : Str` |
| `todos[].id : Str` | `filter : Str` |
| `todos[].title : Str` | `todos : List` |
| `todos[].done : Bool` | `todos[] : {...}` |
| `todos[].editing : Bool` | `todos[].draft : Str` |
| `todos[].draft : Str` | `todos[].id : Str` |
| `draft : Str` | `todos[].title : Str` |
| `filter : Str` | `todos[].done : Bool` |
| `next_id : U64` | `todos[].editing : Bool` |

(a) also gives the right tree for `examples/shared/app.roc` (16 paths, with `shared.auth.user` from `Auth.State` in the type block of `Auth.roc`), `calculator_tpl` and `dvui/pages`.

### 13.3 Shapes

| Shape | (a) script scan | (b) glue |
|---|---|---|
| Nested records, `List(T)`, `List(List(T))` | Yes | Yes |
| Alias in the app | Yes | Only if boink copies it into `Host.roc` |
| Alias in a sibling module (`Auth.State`, in the `Auth :: [].{ ... }` block) | Yes, with a scan of one-tab lines in a type block (new: `scanScript` reads column 0 only) | Only if boink copies the module text into the temp platform |
| Alias in a package module (`core.X`) | Yes: the package path from the app header | Only if the temp platform lists the package |
| Optional field `left ?: U64` | Yes (path `left?`) | **No**: "host boundary forbids optional fields" (compile error). K0 (10.5) gives L3 this exact form for `computed` |
| Default field `port : U16 ?? 8080` | Yes | Not tested |
| Unboxed closure field | Leaf (text) | No: "Host-visible functions ... must be boxed" (2.3 of `docs/DEV-MODEL-KEEP.md`) |
| Tag union, inline or nominal | Leaf with its text | Tags with payload type ids |
| Nominal `:=` or opaque `::` | Leaf (the scan does not open it) | Opens it |
| Type variable (`Pair(Str)` with `x : a`) | Paths right, type text not substituted | Substituted (it is the checked type) |
| A typo in the Model | Not seen (no type check) | Compile error |

### 13.4 Comparison

| Item | (a) script scan | (b) roc glue |
|---|---|---|
| Code in zig/boink | About 100 to 150 lines. `lsp_analyze.zig:430-460` (`fieldsOf`, `itemType`, `Mod.Name` of a sibling) already does most of it. Add: package modules, type-block aliases, `?:` and `??`, the path walk | The same type collection as (a) (to write `Host.roc`), plus: write a temp platform, run `roc glue` as a child process, parse its output. About 250 lines in Zig and a Roc glue spec |
| Time per `boink check` | Under 10 ms (measured 0.00 s, 624 KB) | 0.95 to 1.5 s, 290 to 310 MB per run, warm or cold (`--no-cache` 1.05 s) |
| Moving parts | None new (boink's own parser) | A temp platform, a glue spec, the glue platform ABI of the nightly, the roc binary |
| Robustness to compiler changes | Breaks only on a type syntax change (`:`, `{}`, `List(...)`, `?:`) | Breaks on a glue ABI change. It changed after D4: `TypeInfo` now has `rc` and `shape_id`; the D4 spec `.tmp/d4/layout/Dump.roc` was written for the older form |
| Cannot resolve | Opaque and nominal types (leaf), type variable arguments (text only), types made by a function | Any Model with `?:` or an unboxed closure field: then no tree at all. Types in `app.roc` (it cannot be imported: boink must copy them) |
| Error positions | Each path has its type text in a file, so a file and line are cheap | No source positions |

### 13.5 Decision

| Decision | Reason |
|---|---|
| L1 uses (a), the script scan | (b) is not cleaner. It still needs (a)'s type collection, because the Model type lives in `app.roc`, which a platform cannot import ("is not a platform file", `docs/DEV-MODEL-KEEP.md` 2.3), so boink must copy the types into the temp platform. On top it adds 1 s and 300 MB per check, a glue ABI that changes between nightlies, and a hard failure on `?:` fields, which K0 makes the L3 form of `computed` |

What L1 does:

| Step | Work |
|---|---|
| 1 | Move the walk of `tree.zig` into `zig/boink/src` beside `lsp_analyze.zig` `fieldsOf`, shared by the LSP and `boink check`. Add package modules (`pkg.Mod` from the app header), aliases in a type block (one tab), `?:` and `??` |
| 2 | Find each `Html.scope("...")` and `.writes("...")` string in the app (and its local modules) with the P4 scanner; split the label into paths (`/` from the root, else under the scope) and check each against the path set |
| 3 | A path that goes into a leaf that the scan does not open (opaque, nominal, tag) is "not checked", not an error. A path into a field that is not there is an error with the file and line |

## 14. K1 result

Measured 2026-11-26. The gates ran in a clean worktree at `5bda748` (`.tmp/wt-k1f`); the size work and the 78-app compare ran at `694668d` (`.tmp/wt-k1h`) against a base worktree at the same commit (`5bda748` changes no engine, core or web host file). The worktrees are removed after. Logs: `.tmp/k1/`. Every build and test ran capped (16 GB, no swap) in the shared lock. The design is O5 as 11.8 gives it; this section records what the code does, where it differs, and the size work.

### 14.1 What K1 adds

| Part | Where | What |
|---|---|---|
| ABI | `packages/core/Template.roc` | `Template.Op.branch : Box((Template.Call(s) -> Template(s)))`. A switch branch gets its key in `ev`; the engine passes a `Call` with the model and the env (`branchTemplate`) |
| Glue | web, desktop (Zig and Rust), DVUI | No change. `branch` is an erased callable (`RocErasedCallable`), so `roc glue` gives the same file before and after K1 (web and DVUI: identical output of `platforms/desktop/glue/ZigGlue.roc`; desktop: `scripts/desktop.sh` "glue up to date") |
| Op 16 | `hostlib/engine/compile.zig` (`DERIVE`, `READER_MIN`) | A node: an anchor and a slot of kind `DERIVE`, no child op. `n` 1 (boink): `b` its read set, `a` its place (a write set). The derives are the first slots of their template (slot k is derive k); `Tmpl.nderives` counts them. A derive after another slot, and `n` 0 (the child form of `View.Derive`, K2), are a malformed template. Op 16 is not an attribute, though its code is above 10 (`isAttr`) |
| Readers | `compile.zig`, `engine.zig` (`holeFn`, `readerFn`) | A hole (3, 11 to 14) or a `show` flag (5) whose `n` is 256 or more: `n` = (derive + 1) x 256 + reader. The engine reads `n` from the op through the hole's `name` (`Hole.name` and `Slot.key` point to the op's `a`), so `Hole` and `Slot` do not grow. It calls the `text` of op `reader` of that derive's table, in the nearest block at or above the hole's block that has derives |
| Derive slot | `engine.zig` (`runDerives`, `tableOf`, `setTable`) | The slot state keeps the table as the bytes of its `key` (a derive has no key): no new list type. Mount: before the holes of the block. Refresh: at the start of `refreshBlock`, in op order, only when the read set meets the write; `[]` keeps the old table (no allocation); a new table replaces it (the old one is dropped) and the place joins the write |
| Place join | `engine.zig` (`joinWrite`) | The only place where a write grows during a refresh: `DEPS` and `KDEPS` get `writeMask(place)`. H1 (12.6) makes this one `\|` a `joinSets` |
| Drop | `engine.zig` (`dropTable`, `freeBlock`) | On replace and on block free. `H.dropTable` when the host has it, else `RocTemplate.decref` (web, desktop, DVUI). Not `H.dropLowered`: the desktop's `dropLowered` only drops op lists that `H.lowered` kept |
| Bad table | `engine.zig` (`badDerive`) | One message for a table that does not start with op 16 and for a reader with no derive, a missing derive, or an op past the table (each message is wasm data) |
| Order error | `engine.zig` (`deriveOrder`) | A derive whose read set meets the place of a later derive fails at load. Check host only (`DEBUG`): a release host trusts the order (boink sorts or rejects, K3) |
| Check host | `engine.zig` (`verifyDerives`) | After a refresh that skipped something, each table's op 0 is called again: a table that is not `[]` gives "broken promise: derived: after the "<event>" write, derive <k> has a new value, but the write missed its read set: its labels must name each field it reads" |
| Kind 11 report | - | Not needed: the engine sees `[]` or a new table, so no `Ctx` method was added |
| `View.Derive` | `View.roc`, `Lift.roc`, `Template.roc`, `TestHost.roc` | The variant of 11.2, its lift, its static render (from nothing), its lowering and its `TestHost` node (`LDerive`: a changed value remounts the child, the same value refreshes it). No constructor yet: `View.computed` is K2, so no app makes one |
| Lowering at run time | `Template.roc` (`part_box`) | One boxed body lowers a switch branch and a derive table: `lower_node` takes a stack of roots, and a derive's table is the roots `[child, Derive(next)]`, so op 0 is the next derive with no list concat |
| Example and test | `examples/derived.roc`, `tests/e2e/derived_test.roc` (part 2) | An op list written by hand in boink's future shape (`half = n // 2`, two readers: a text and a `show` flag). `scripts/roc-build-app.sh` builds an app that exposes `ops` and has no `.boink` file the ops way |
| Web host | `platforms/web/host/host.zig` | The dead `hint_quiet` line is gone (manager's request). No other change |
| boink | `zig/boink/src/gen.zig`, `tests/boink` | The switch branch closure takes the `Call` (`Box.box(\|boink_c\| ...)`, `boink_c.ev` as the key); 4 goldens and the `shape` tests of 4 cases (`br({ model: ..., env: [], ev: k, block: 0 })`). Goldens regenerated with the boink of `5bda748`: no other golden changed |

### 14.2 Tests and mutants

| Test | Result | Mutant (killed) |
|---|---|---|
| `hostlib/engine/engine_derive_test.zig`, test 1: an equal value calls no reader and makes no engine allocation; a changed value wakes only its 2 readers (the title hole is not called); a write the read set misses runs no derive; the testing allocator finds no leak | Pass (82/82 engine tests with the keyed fuzz of FZ1) | No place join; derive ignores its read set; no drop on replace (leak); no drop on free (leak); `[]` treated as a new table; a reader calls the hole's own function in place of its derive's |
| `engine_derive_test.zig`, test 2: a derive with a too narrow read set gives the "derived" line | Pass | No "derived" line |
| `tests/e2e/derived_test.roc`: calls 1, 3, 1 for the `n` writes (equal value: only the `n` hole), 1 for the title write, the `show` mounts, law `ok 6`, no promise line | Pass | The derive reads `title` in place of `n`: fails (`Mismatch(Inc2, "half 0")`: the readers stay stale) |
| `packages/core` (`roc test`): the op 16 lowering and its table, `View.render` of a derive, `TestHost` (equal value: no write; changed value: remount; lawful) | 103 passed | - |

Every mutant runs as its own capped job (`.tmp/k1/mutants.py`, `.tmp/k1/e2e-mutant.sh`): each is killed by a failed test (an assertion, a leak, the panic "a bad derive table or reader", or a panic in the test's stub function), not by a compile error.

### 14.3 Gates

| Gate | Result |
|---|---|
| e2e-web-1, e2e-web-2 | 26/26 and 27/27 (with `derived_test`); allocs within `tests/e2e/alloc_limits.txt` (no line changed) |
| parity-web, l3-sets | all scripts passed; 21 passed, 0 failed |
| boink-test (goldens) | pass (98 PASS lines), with the boink hunks of 14.1 |
| boink-lsp-test | 0 failed |
| desktop-test | Run as 10 jobs of 600 s or less (the apps and `crt`, then `sched`, `fiberpf`, `scripted`, `ui`, `sets`, `allocs`, `dev`, `net`, `real`; the same split as CI1's `desktop-test-1` and `desktop-test-2`). All pass except 5 `ui` scripts, `parity/flip/flip_{reorder,leave,revive,reduce,remove}`: the exit line gives `blocks 14` where the `.expected` file has `blocks 9`. The same failure is in a base worktree at `5bda748` with no K1 change (`desktop.sh ui parity/flip/flip_reorder`): the second list of `flip_batch` (3533d86) adds 5 blocks to `flip_desktop.roc`, and the desktop `.expected` files were not blessed. Not a K1 failure. Glue up to date; `SCHED_CALLS` ticker 202 (limit 233); alloc limits unchanged |
| desktop-window | pass |
| dvui-check, dvui-test-engine, dvui-test-sched, dvui-test-walk -Ddvui | pass; live 0 and tree nodes 0 at every exit |
| sizes (`scripts/perf-record.sh sizes`) | 9 of 12 lines over budget (14.4). Budgets not changed: the manager decides at commit |
| Render law | `ok` on every e2e test, `derived_test` `ok 6`; DVUI law after each event |

### 14.4 Sizes

Release wasm, `--opt=speed`, 78 apps (`-Dboink-release`) against the base worktree. Engine side, web release host object (code bytes of all functions): 221,118 -> 222,567 B, +1,449 B.

| Apps | Δ (B) |
|---|---|
| 38 Joy and calculator apps | 0 (byte-identical) |
| Template apps: `jsbench_tpl`, `outer_tpl`, `todomvc_tpl`, `stress_tpl` (engine only: their Roc side does not change) | +1,294, +1,297, +1,297, +1,304 |
| `calculator_tpl`, `parts_tpl` (it has a plain L3 view) | +1,559, +2,229 |
| Most L3 apps: `shared`, `jsbench`, `chat`, `sockets`, `await`, `promises`, `search`, `tasks`, `counter`, `debounce`, `fetch`, `keyboard`, `modal`, `navigation`, `ports`, `upload`, `structured`, `time`, `copies`, `drops`, `edits`, `review`, `tables` | +1,553 to +1,595 (engine, and about +265 for the `Derive` arm in `roc_view`) |
| `scopes`, `subs`, `hydrate`, `svg`, `blocks`, `scheme`, `widgets`, `biglist` (more `View` matches: lifts, switches) | +1,704 to +2,145 |
| `todomvc`, `keys`, `stress` | +2,292, +2,831, +3,608 |
| `derived` (new) | 63,954 B |

`scripts/perf-record.sh sizes` at `5bda748` (record, then budget = record + 1 %): counter 67,672 -> 69,011 (budget 68,352), jsbench 91,581 -> 92,891 (92,544), todomvc 113,038 -> 115,100 (114,176), stress 140,882 -> 143,159 (142,336), shared 94,194 -> 95,449 (95,168), outer_tpl 66,833 -> 68,055 (67,520), jsbench_tpl 78,830 -> 80,050 (79,680), todomvc_tpl 95,259 -> 96,481 (96,256), jsbench_tpl speed 97,527 -> 98,821 (98,560): over; widgets 325,485 -> 327,289 (328,768): within. runtime.js does not change.

Release `--opt=size` (the "sizes" apps, at `694668d`): counter 67,672 -> 69,011 (+1,339), jsbench 91,581 -> 92,891 (+1,310), todomvc 113,038 -> 115,100 (+2,062), stress 140,882 -> 143,159 (+2,277), shared 94,194 -> 95,449 (+1,255), outer_tpl 66,833 -> 68,055 (+1,222), widgets 325,485 -> 327,289 (+1,804), todomvc_tpl 95,259 -> 96,481 (+1,222).

The size work, step by step (release speed, Δ against the base):

| Step | Host code | counter | todomvc | keys | stress | todomvc_tpl |
|---|---|---|---|---|---|---|
| First K1 (a `drv` list per block, `rd: u32` in `Hole`) | +2,316 | +2,423 | +5,992 | +6,335 | +4,243 | +2,118 |
| Op 16 as a node slot, no derive list | +1,956 | +2,101 | +5,656 | +5,999 | +3,907 | +1,782 |
| Reader mark `u16` in the padding of `Hole` (the larger `Hole` broke function merging, about 400 B) | +1,558 | +1,718 | +5,272 | +5,616 | +3,528 | +1,399 |
| One `part_box` for switch and derive, with a concat of ops | +1,516 | +1,447 | +5,679 | +6,605 | +4,117 | +1,363 |
| No concat: the derive table is lowered from the roots `[child, Derive(next)]` | +1,516 | +1,629 | +2,358 | +2,897 | +3,674 | +1,363 |
| Reader mark read from the op (no field), one fail message | +1,449 | +1,563 | +2,292 | +2,831 | +3,608 | +1,297 |

Tried and not kept: one `addSlot` for all slot sites (no gain); one shared lift closure `lv` for switch and derive (stress -177, todomvc +199, keys +377).

Why `todomvc`, `keys` and `stress` grew by +4.2 to +6.3 KB (step a of the size work), found with `--debug` builds (function names):

| Cause | Bytes | Fix |
|---|---|---|
| `dev_wrappers.roc_builtins_list_concat` for `List(Template.Op)`: the derive table put op 16 in front of the lowered child with a concat, a new specialization of `List.concat` | +5,454 (todomvc), +7,612 (keys) | Kept out: `lower_node` takes a stack of roots, so op 16 comes from the `Derive(next)` root |
| A second copy of `lower_node` in the derive's boxed closure | about +1,000 | One `part_box` body for switch and derive |
| The `Derive` arm in each function that matches on `View`: `roc_view` (+54 to +308), the lift (`lift_derive` calls `lift`, whose first level LLVM inlines into the closure) and the run-time lowering | todomvc +938, keys about +1,500, stress +2,233 | Not fixed (step d) |

Where the remaining engine bytes go (host object, functions):

| Function | Bytes | Note |
|---|---|---|
| `Template.decref` | +536 | was inlined in `freeEntry` (-473 there): net +63. A second caller (`dropTable`) puts it out of line |
| `runDerives` | +484 | mount and refresh in one function |
| `readerFn` | +179 | the walk to the block with derives and the bounds checks |
| `Compiler.node` | +158 | op 16 as a slot, its place set, the count |
| `freeBlock` | +157 | the drop of the tables |
| `setTable` | +116 | the table into the slot's `key` bytes |
| `runHole`, `refreshBlock`, `mountBlock`, `dropTable`, `branchTemplate`, `skip`, other | +292 | `holeFn` at 5 call sites, the two `runDerives` calls, the `Call` of a branch |

Can the cost for an app with no derive go below +1,100 B? No, not without a build change:

| Question | Answer |
|---|---|
| Dead-strip the derive engine when no op 16 is in the app (step c) | Not possible. The engine is one host object, linked before the app's op lists exist; the app's ops are data, read at run time. `runDerives` is called from `mountBlock` and `refreshBlock`, `readerFn` from every hole call, and the drop from `freeBlock`, so the linker keeps them in every app. Only a build that knows the app has no derive could drop them: a host flavor (an axis, excluded by the manager) or a link-time symbol from the app, which the Roc build does not give |
| `View.Derive` at no cost in an app that never builds one (step d) | Not possible in Roc as it is. A variant of `View` is in every `match` on `View` (the static render, the lift, the lowering, `TestHost`), and Roc compiles every arm: no app-wide dead-variant pass. It costs about +265 B in a plain L3 app and up to about +2,300 B in an app with lifts (stress). The only way to pay 0 now is to add the variant in K2 with `View.computed`, where the apps that use it pay |
| The floor | The template apps show the engine alone: +1,297 B. The +1,449 B of engine code is about 1,100 B of required work (run, reader lookup, table keep and drop, op 16 in the compiler) plus the out-of-line `decref` and the `holeFn` call sites |

Decision (desktop manager, 2026-11-26): accepted; budgets raised in perf/sizes.tsv; the View.Derive arm cost goes away only if Roc gets dead-variant removal; the engine part needs a flavor axis, which is excluded.

User decision (2026-11-26, relayed by session 06): the K1 size increase is accepted; the raised budgets in `perf/sizes.tsv` stay.

### 14.5 Calls

No existing count changed: the e2e hole counts, l3-sets, the desktop `SCHED_CALLS` and the DVUI `expect calls` lines pass as before. Derive calls are not hole calls: `STAT_CALLS` (and `TestHost.evals`) do not count them.
