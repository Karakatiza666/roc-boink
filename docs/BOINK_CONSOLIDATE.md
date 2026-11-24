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
| Reactivity model | Place tracking stays (`hostlib/engine/README.md` "Three stages"). No signals |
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

Recommendation for K0 to confirm: O1 for templates, the lens form for L3.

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
| boink syntax | `<boink:effect key={query} writes="results" on={ctx.run!(\|io\| search!(query, io))} />` replaces `<boink:task key=...>` |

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
| 8 | K0 to K4 | desktop | On today's path bits (F14) |
| 9 | X0 to X3 | desktop | After K1 and A9 (both change subscription handling) |
| 10 | H0 to H3 | desktop | Last: the risky one. H1 (H-lite), C0 (d) again with the synthetic app, then H3 only by its rule (5.2) |
| any | C4d, C5 | desktop, manager | C4d after C4b; C5 with each step's docs, then a sweep |

Files held (do not edit while held):

| Holder | Files | Until |
|---|---|---|
| S5 (boink) | `zig/boink/src/main.zig`, `dev.zig`, `keep.zig`, `flavor.zig`, `build.zig` (web flavor functions), `tests/boink/dev_keep/run.sh` | S5 commit |
| M0/M1 (boink) | `packages/html/Html.roc`, `platforms/web/www/runtime.js` | M1 commit |
| A4 to A10 (boink) | `hostlib/engine/*`, `packages/core/*`, `zig/boink/src/gen.zig`, `parse.zig`, `platforms/web/host/*` | Each A step's commit; the whole range from A4 to A10 for the engine |

### 6.2 Steps

Gate words: "sizes" is the release wasm of counter, jsbench, TodoMVC, stress, shared, `outer_tpl` and widgets (`--opt=size`) against the commit before, with the budget in the row; "calls" is `scripts/boink-ops-diff.sh`, `scripts/l3-sets.sh` and the hole counts in the e2e tests; "allocs" is `tests/e2e/alloc_limits.txt`; "web" is e2e-web-1 and e2e-web-2 (a new test gets a line in `tests/e2e/parts.txt`); "desktop" is the desktop host build, `scripts/desktop.sh test` (desktop-test), `tests/desktop/alloc_limits.txt` and `SCHED_CALLS` (`scripts/desktop.sh:303`); "DVUI" is `dvui-check`, `dvui-test-engine`, `dvui-test` and the `expect calls` lines of `tests/dvui/scripts/*.txt`; "goldens" is `zig build boink-test` (HTML goldens included). [E] marks a step in `hostlib/engine` (shared with the desktop and DVUI hosts); [C] one in `packages/core`. Owner of every step: the desktop session.

| Step | Work | Files | Gate (budget) | Depends on |
|---|---|---|---|---|
| C0 | Measure gates, the fingerprint, quiet in DVUI, read paths, `SLOT_KEYED` | `.tmp/c0/` | Done (section 9) | - |
| C1 [E][C] | Remove the `focus_keyed` engine path; an unmarked op 7 `n` 0 is a plain scope | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig`, `packages/core/Template.roc`, `View.roc` (doc), `TestHost.roc` | New unit test: an unmarked op 7 `n` 0 makes no slot and its holes refresh; `zig build test`; calls and allocs equal; sizes equal or smaller; web; desktop; DVUI | C0 |
| C2 [E][C] | Remove the fingerprint; an `each_with` whose set is all refreshes every item after any write that reaches it, item writes too | `packages/core/Lift.roc`, `View.roc`, `TestHost.roc`, `tests/unit/SharedTests.roc`, `zig/boink/src/gen.zig`, `hostlib/engine/engine.zig`, goldens | New test: an unlabelled `each_with`, a row write of the shared state shows in every row (fails with no fingerprint and the old origin rule); `SharedTests` expects updated; `SHARED_BUY_CALLS`, `OUTER_MARK_CALLS` unchanged; calls; allocs; sizes: shared, `outer_tpl`, widgets smaller by 3 KB or more, the rest equal or smaller (F19); goldens (boink version up); web; desktop; DVUI | C0 |
| C3 | Remove `each_eq`, `focus_eq`, `memo`, `each_policy` from `Html`; the web G axis and its 2 bundles; desktop `gates=false` by default; `examples/gates.roc` and `gates_test` go (DVUI keeps `tests/dvui/apps/gates.roc`); `edits.roc` loses its `each_eq` list; the `TestHostTests` gate expects move to `Lift` forms; the 3.1 workaround in the `Html` docs | `packages/html/Html.roc`, `zig/boink/src/flavor.zig`, `build.zig`, `scripts/release.sh`, `examples/`, `tests/e2e/`, `tests/unit/TestHostTests.roc`, `tests/e2e/parts.txt`; `platforms/desktop/host/build.rs`, `scripts/desktop.sh` | Shorter export list; default release sizes equal; `tests/boink/flavor/` golden; web (`scripts/e2e-web-parts.sh check`); desktop (engine text about -4,979 B, `SCHED_CALLS` equal); DVUI. **Done** (2026-11-24, 9.7) | C0, S5, S6 |
| C4a | DVUI baseline: hole calls of every DVUI script and app, recorded | `.tmp/c4/` | A table in this doc | C0 |
| C4b | DVUI labels: `sets` in the DVUI host, `Dvui.scope` and `.writes` (`Prop.writes`), labels in the DVUI apps | `platforms/dvui/host/engine/engine.zig`, `packages/dvui/Dvui.roc`, `Prop.roc`, `examples/dvui/`, `tests/dvui/` | DVUI; hole calls per script equal or lower than C4a; DVUI host size growth stated; nothing outside DVUI changes | C4a |
| C4c [E][C] | Remove `.quiet()`, `Prop.quiet`, `Attr.quiet`, the quiet bit outside `on_select` (the select mode), `hint_quiet` | `packages/dvui/Prop.roc`, the 5 DVUI files, `packages/core/Attr.roc`, `Template.roc`, `TestHost.roc`, `hostlib/engine/compile.zig`, `engine.zig`; desktop and DVUI adapters (hint strings) | DVUI hole calls as after C4b; web and desktop sizes equal or smaller; calls equal; web; desktop | C4b; before A4 or after A10 |
| C4d | Measure DVUI with labels, gates on and off; decide the gate engine (if DVUI no longer needs it: a step to remove it, the `Lift` gated forms and the nosets host) | `.tmp/c4/` | A table and a decision in this doc | C4b |
| C5 | Docs: signals doc 4.6, 4.7 rows; `hostlib/engine/README.md`; writes doc 3.6, 5; `docs/TEMPLATE_TARGETS.md:22`, `:81` (gates are DVUI only, F22); CHANGELOG | docs | Links and line numbers checked against the tree | C1 to C4 |
| K0 | Decide the place (4.1.1): build O1 and O2 in TodoMVC template copies, measure size and calls; record why O3 and O4 are or are not possible; record the decision in this doc | `experiments/k0-place/` (no held file; may run early) | A table of measured bytes and calls; the decision | C0 |
| K1 [E][C] | Engine and core: `Sub("derive", ...)` at the root, run at mount and before the pass, kind 11 cut-off, `\|` of its paths into the write, the order load error; check host lines; `View.render` and `TestHost` apply derives; the adapters pass kind 11 | `hostlib/engine/*.zig`, `packages/core/{Ctx,View,Template,TestHost}.roc`, `platforms/web/host/`; `platforms/desktop/engine/engine.zig`; DVUI host if it runs derives | New `tests/e2e/derived_test.roc`; a mutant with a too narrow read label fails on the check host; render law; sizes: at most +400 B per app with no derive; allocs; web; desktop; DVUI | K0 |
| K2 | L3 `Html.computed`; L3 TodoMVC uses it for `left` | `packages/html/Html.roc`, `examples/todomvc/` | TodoMVC calls equal or lower, its 15 tests; size of TodoMVC stated | K1, M1 |
| K3 | boink `{@derived x : T = e}` with its errors (O1, or K0's choice); template TodoMVC uses it; `boink explain` | `zig/boink/src/{parse,gen,scope}.zig`, goldens; `zig/boink/src/lsp_analyze.zig` | Goldens (new `tests/boink/derived`, `err_derived_*`); boink-lsp-test (a new check fails without the change); calls; web | K2 |
| K4 | Later: a derive in an item | engine, core, boink | Its own probe | K3 |
| X0 | New `tests/e2e/effect_test.roc`, failing first: a key that changes 3 times gives 1 compile and 2 cancels | `tests/e2e/`, an example | The test fails on today's `task_of` (3 compiles) | K1, A9 |
| X1 [C] | `View.effect`, `Html.effect` (4.2); `Html.task_of` goes; `View.task_of` is `View.effect`; `View.load` on `effect`; the 6 desktop sched apps move to `Html.effect` | `packages/core/View.roc`, `packages/html/Html.roc`, `tests/desktop/sched/apps/*.roc` | X0 passes; desktop sched seeds 0 to 20 and `SCHED_CALLS`; DVUI search script unchanged; sizes: at most +200 B per app that uses `effect`, others equal; web; desktop | X0 |
| X2 | boink `<boink:effect key=... writes=...>` replaces `<boink:task key=...>`; the key's read set from boink; the check host checks `writes=` | `zig/boink/src/gen.zig`, `parse.zig`, goldens; `lsp_analyze.zig` | Goldens `m3`; a mutant with a wrong `writes=` fails on the check host; boink-lsp-test; `stress_tpl` calls equal or lower | X1 |
| X3 | Docs: README "Limits of place tracking" rows; signals doc E4 note | docs | - | K3, X2 |
| H0 | The synthetic app generator: wide 1,000, deep 1,000, wide 10,000 places (L3 nested scopes), a script of 100 writes each; today's calls | `experiments/h0-places/` | Calls recorded per shape | X3 |
| H1 [E] | H-lite (5.1): uncapped write table, write sets as `u32` set ids in the `u64` ABI, root fields kept first, nearest kept prefix, bit 63 only for overlapping overflow paths | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig`; `platforms/web/host/host.zig` (set id) | Calls on every example identical; synthetic calls recorded per shape; unit tests: a write past 63 paths is not all, a late read path gets its prefix bit; sizes at most +300 B; allocs; web; desktop; DVUI | H0 |
| H2 | boink: past 64 paths in one file, a label scope with the exact paths around the op, in place of the fold to the root field or all (F2) | `zig/boink/src/gen.zig`, goldens | New golden with 70 paths in one file: no fold; `boink explain` shows the scopes; HTML goldens and examples byte-identical (no example has more than 30 paths) | H1 |
| H3 [E] | Region bits (5.1), only when H1 leaves more than 5 % extra calls on a synthetic shape | `hostlib/engine/compile.zig`, `engine.zig`, `engine_dev_test.zig` | Synthetic calls: 0 extra per shape; example calls equal or lower; unit tests: 64 paths in one region, a late branch, `devSwap`, nested eaches with edit reports (the `EDITS` depth); sizes at most +800 B net of H1 per app; allocs; web; desktop; DVUI | H1, H2 |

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
