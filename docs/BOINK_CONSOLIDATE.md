# Boink: consolidate on labels; `computed`, `effect` and many places

Status: design and step plan, 2026-11-24. No code is changed by this document. The measurements are step C0. Base: `0620bbe` and the W7 state of `docs/BOINK_WRITES.md`.

Evidence labels: [source] read in the named code or doc at path:line; [inferred] reasoning, not checked.

| Short name | Document |
|---|---|
| writes doc | `docs/BOINK_WRITES.md` (W0 to W7, sections 3 to 10) |
| signals doc | `docs/BOINK_SIGNALS.md` (4.6 update rule, 8.1 limits E1 to E11) |
| boink doc | `docs/TEMPLATES_DESIGN.md` (5.11 sets, 5.12 derived index lists) |
| flavors doc | `docs/BUILD_FLAVORS.md` (axes, steps S1 to S8) |
| animation doc | `docs/ANIMATION_DESIGN.md` (steps A4 to A10) |

## 1. The decision (user, 2026-11-24)

| Point | Decision |
|---|---|
| Reactivity model | Place tracking stays (`hostlib/engine/README.md` "Three stages"). No signals |
| The model of change | Lens scope (types), labels (read and write sets) and the cell compare. Remove the older narrowing methods that labels make unnecessary, and remove deprecated features. No deprecation period: there are no outside users |
| After the consolidation | `computed` (a cached derived place) and `effect` (a keyed node that runs a task) |
| Scale | The read mask stays a `u64`, but stays precise with many places (section 5) |

## 2. What the code says (corrections to the starting list)

| Starting list said | The code says |
|---|---|
| `quiet` stays only for DVUI | True, and smaller than the list thought. With sets the engine keeps the quiet bit only for `on_select` (code 23, the select refresh) [source: `hostlib/engine/compile.zig:89`, `:1018` `setsMode`]. What is left: `Attr.quiet` [source: `packages/core/Attr.roc:42-47`], `Prop.quiet` and its users in DVUI [source: `packages/dvui/Prop.roc:60-61`; `examples/dvui/todos.roc`, `examples/dvui/tailwind/todos.roc`, `tests/dvui/apps/todos_css.roc`] |
| The template "view flavor" has no labels | Gone since W7: a template app builds on its op list, which always has sets (writes doc 7, W7 result (2); boink 0.14.0). No template is unlabelled |
| `each_shared` fingerprint | `each_shared` is gone (W6). What is left is the `each_with` fingerprint, `EachBy` kind 1 with `Str.inspect` [source: `packages/core/Lift.roc:210-211`; `zig/boink/src/gen.zig:2445-2461`]. The engine calls it only when the each's watched set resolves to all [source: `hostlib/engine/engine.zig:963`]. Every `each_with` in the repository is labelled (`packages/ui/Ui.roc:106`, `:531`, `examples/shared/app.roc:78`) |
| Gates: measure, then decide | DVUI cannot lose them: every `Dvui.each`, `Dvui.focus` and `Dvui.each_with` is gated [source: `packages/dvui/Dvui.roc:1332`, `:1357`, `:1413`], and the DVUI host has no sets [source: `platforms/dvui/host/engine/engine.zig:111-119`, no `sets` decl]. So the gate engine stays in `hostlib/engine`. Only the `Html` forms, the web G axis and the desktop default are open. Users outside DVUI: `examples/gates.roc` and one `each_eq` in `examples/edits.roc:93` |
| The limit is 63 read paths | Worse. `PATH` keeps 63 paths, read and write together [source: `compile.zig:459-461`, `:477-494`]. A read path past the read bits gets bit 63, and `maskOf` sets bit 63 for every write that is not empty [source: `compile.zig:504-507`]. So a hole that reads a late path wakes on every write, not only on writes of late paths. A write of a path past `PATH` is all [source: `compile.zig:487`, `:505`] |
| `task_of` is the early `effect` | True, with a cost: it is a `Switch` of kind 0 [source: `packages/core/View.roc:92-93`], so the engine compiles one branch template for each new key (E8 cache, signals doc 8.1). boink's keyed task keeps "all" [source: `docs/TEMPLATES_DESIGN.md:455`] |
| (not in the list) | The `focus_keyed` engine path is dead. No form makes a plain op 7 with `n` 0 since W6 [source: `packages/core/View.roc:42-45`; producers only `Lift.scope` and `Lift.stored` with byte 1, `packages/core/Lift.roc:45`, `:543`]. Its slot kind, skip rule and origin step stay in the engine [source: `hostlib/engine/engine.zig:741`, `:848-858`, `:1750`] |

## 3. Mechanisms: keep or remove

| Mechanism | Verdict | Reason | Users | What removal needs |
|---|---|---|---|---|
| `focus_keyed` engine path (`SLOT_KEYED`, the sibling skip, `.keyed` origin steps, `Why.keyed`) | Remove (C1) | Dead: no producer | A test in `packages/core/Template.roc:246` | Engine and compiler code out; `View.Keyed` stays as the carrier of label scopes and stored marks |
| `each_with` fingerprint (`Str.inspect` watched hole, `TestHost` `HasDeps`) | Remove (C2) | Labels replaced it. An unlabelled `each_with` then refreshes all items after a write that reaches it: wider, never wrong. The check host's "all" report names it | None in the repository with an "all" set (C0 confirms); DVUI uses `each_with_eq`, a gate, not the fingerprint | `Lift.each_with`, boink's outer-field `{#each}`, `watchChanged`, `TestHost`; goldens; smaller apps that use `each_with` [inferred] |
| `Html.each_eq`, `Html.focus_eq`, the web G axis, the desktop gates default | Remove (C3) if C0 finds no scenario where they win; else keep as opt-in for "all" writes | Labels and edit reports cover handlers. Gates still help a root reply or task write in plain Roc, which is "all" (writes doc 3.5) | `examples/gates.roc`, `examples/edits.roc:93`, `tests/e2e/gates_test.roc` | `Html` exports; `flavor.zig` G rows and the two `-gates` release bundles (after S4); `BOINK_ENGINE_GATES` default 0 in `platforms/desktop/host/build.rs:52`. The engine's gate code stays for DVUI |
| `Html.each_policy` | Remove (C3) | A gated form; "no app in the repository uses it, only tests" (writes doc 5) | `tests/unit/TestHostTests.roc` | `Lift.each_policy` stays for DVUI |
| `Html.memo` | Remove after `computed` (K3) | `computed` plus a labelled `focus` gives the same with no gate | None outside DVUI and tests | `Lift.memo` stays for `Dvui.memo` |
| `Attr.quiet`, the quiet bit outside `on_select` | User decision (C4) | Labels replaced it on web and desktop. DVUI has no sets and no `Dvui.scope`, so its only narrowing besides gates is this hint | DVUI frontend and 4 DVUI apps | A DVUI change: `Prop.quiet` becomes the identity or goes. `docs/TEMPLATE_TARGETS.md:197` lists "the deprecation removals" as out of the T8 exception, so this needs the user. To use labels instead, DVUI needs `sets` in its host, `scope` and `.writes` in `Dvui`, and labels in its apps: feature work, also outside the exception |
| `keeps_items` / shape mode | Keep | It says "kept items did not change" after a list change. A label cannot say that; `rows[]` says the list stays, the opposite case | `examples/todomvc/app.roc:52`, jsbench, tasks, blocks | - |
| `up` mode (`on_list`, `on_select`) | Keep | It states the origin, not what changed. `on_select` keeps the quiet bit as the select refresh; after C4 its name is the select mode | each item handlers | - |
| `focus_policy` | Keep | A policy (an invariant), not a narrowing form | DVUI pages example | - |
| Unlabelled hand-written L3 ("all") | Keep | The safe fallback. Plain code runs with no labels | Every L3 part outside a scope | - |
| `release-nosets` host (N axis) | Keep while DVUI lives | It is the only web build of the engine's no-sets path, which DVUI runs; it is the baseline of `scripts/boink-ops-diff.sh` | 2 scripts | Goes with DVUI |
| `Lift.focus_with`, `focus_shared`, `each_shared_eq`, `each_eq_computed`, `each_with_eq` | Keep while DVUI lives | Only `Dvui.roc` uses them | DVUI | Goes with DVUI |
| DVUI deprecated forms (typed `Style` fields, `Dvui.layout(Dvui)`) | Leave frozen | Out of the T8 exception (`docs/TEMPLATE_TARGETS.md:197`) | DVUI apps | User decision |
| Generated lenses for L3 (writes doc 8) | Not now | Its trigger, "the check host finds wrong names in real use", has not fired [inferred: no such line in the CHANGELOG]. The role of L3 is open (writes doc 10). A generator must read the model type, which boink does not parse (P3) | - | Revisit after X3, or when a wrong label reaches a release |

## 4. `computed` and `effect`

Both keep the rules of the writes doc 10, last paragraph: one model, a handler is `s -> s`, no framework type in a user's signature, no free-standing cells.

### 4.1 `computed`: a cached derived place

| Question | Design |
|---|---|
| Where the value lives | In a field of the user's model that the user declares (`left : U64`). The engine writes it; no cell outside the model. A host cache would need a slot of the value's type in every host's call layout (boink doc 5.12), so it is rejected |
| Its label | The path of its field (`left`). Holes read it by place, as any field |
| Its read set | boink: the bindings of its expression (as a hole, boink doc 5.11). L3: the label scope around it, or all at the root: a promise, checked |
| Carrier | No new `View` variant (each variant costs code in each lift, boink doc 7.2): `Sub("derive", reads, On("derive <writes>", 0, With(act)))`. The engine handles kind `derive` itself and does not pass it to the host |
| When it runs | At mount, before the root holes. Then at the start of each `refreshAll`, before the top-down pass, when its read mask meets the write's mask (all for replies, task writes and hosts without sets) |
| Glitch freedom | All derives run before any hole, in one pass, in source order. A derive that reads a later derive's place is a load error (L3) or sorted by boink |
| Equality cut-off | The act compares the new value with the field (`==`) and writes only a change; then it reports `Ctx.say!` kind 11. No report: its place is not added to the write, so it wakes nothing |
| Scope | Root level only in K1 to K3. A derive in an item (a field of the item) is K4, later |
| Check host | After each refresh, run every derive again and compare: a changed value is a "derived" line (a read label that is too narrow). A handler that writes a derived place is a "derived written" line |
| Static render, `TestHost` | Both apply the derives before they read the model (render law); `Ctx.none` takes the report |
| Kept model (D4) | The field is saved with the model; the mount runs the derives again, so a stale saved value is harmless |
| Cost | One Roc call per derive whose inputs changed, not one per hole that reads it. E4 stays: the recompute is from nothing, O(n) for `todos.keep_if(...).len()` |
| Derived index lists (boink doc 5.12) | Stay for a writable filtered `{#each}`: its items are source items. A computed list is a copy, for reading only |

L3 API (checked with `roc check` on stand-in types, `.tmp/consolidate/sketch.roc`):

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

# In a view: reads `todos`, writes `left`.
Html.scope("todos", Html.computed("left", left_lens, |m| m.todos.keep_if(|t| !t.done).len()))
```

boink syntax (Svelte 5 `let left = $derived(...)` as the reference), at the root of an app template:

```
{@derived left = todos.keep_if(|t| !t.done).len()}
```

| boink rule | Error |
|---|---|
| `left` is a field of `Model` | DERIVED: "`left` is not a field of Model" |
| No handler statement writes `left` | DERIVED WRITTEN |
| No cycle between derives | DERIVED CYCLE |

### 4.2 `effect`: a keyed node that runs a task

| Question | Design |
|---|---|
| What it is | `task_of` with three fixes: one template for all keys, a read set for its key, and a name |
| Node | `Switch(1, key, \|_\| Sub("task", ...))`: kind 1 remounts one template [source: E8, `View.remount`]. The engine gives the current key to the task node at mount, in its argument ("name key"). Today kind 0 compiles a template for each key [source: `packages/core/View.roc:93`] |
| Key change | The old node's block is freed, which cancels its task (cleanup: the task sees `Err(Canceled)`); the new node mounts and starts the task. As today |
| Lifetime | The block where it is placed: the root, a `show` part, an item. As today |
| Read set | The read set of its key hole (the switch slot's `deps`, already skipped when the write misses it [source: `engine.zig:810`]). boink: the key's bindings, not "all" |
| Write set | Its task writes write the label scope around it (W7: a subscription's tasks write its set). In templates: all, unless the user states `writes=` (open question 3) |
| An effect returns writes, not mutation | The task writes through `io.write!(\|m\| ...)`: an `s -> s` |
| L3 API | `Html.effect : (s -> Str), (Str, Io(s) => Try({}, [Canceled, ..e])) -> View(s)`, the type of `task_of`. `Html.task_of` goes (no alias); `View.task_of` stays only because frozen DVUI calls it (`packages/dvui/Dvui.roc:1445`), now defined as `View.effect`, so DVUI gets the fix with no DVUI change; `View.load` is built on `effect`; unkeyed `task` stays |
| boink syntax | `<boink:effect key={query} on={ctx.run!(\|io\| search!(query, io))} />` replaces `<boink:task key=...>` |

## 5. Scale: many places in a `u64` mask

### 5.1 Today

| Fact | Where |
|---|---|
| One app-wide table `PATH` of at most 63 paths, read and write paths together | `compile.zig:459-466`, `:477-494` |
| A read path past the read bits gets bit 63 (`OVERFLOW`) | `compile.zig:489` |
| Every write that is not empty sets bit 63 | `compile.zig:507` |
| A write of a path past `PATH` is all | `compile.zig:487`, `:505` |
| boink folds paths past 64 in one template into their prefixes | writes doc 3.1, "Who writes which token" |
| Write sets are bits of `PATH` (`Handler.deps`, `subs.deps`, `reply`, `edits`), kept by the hosts with each pending reply (`ACT_DEPS`) | `compile.zig:316`; `engine.zig:935` |
| Each slot child is its own engine template: each item, `show` part, branch | `compile.zig:968-980` |

### 5.2 Candidates

App shape for the estimates [inferred]: N paths in T templates (about 15 read paths each), a hole reads r = 1 to 2 paths, a write wakes w = 2 to 5 read paths. "Extra wakes" is the share of labelled holes that wake on a write that does not touch them. A false wake is an extra call, never a missed one; on a keys hole it is a keys call and a reconcile.

| Candidate | Extra wakes, N = 64 | 256 | 1,000 | 10,000 | Work per write | Memory | Wasm [inferred] | Late `switch`, `devSwap` |
|---|---|---|---|---|---|---|---|---|
| Today | about 2 % | about 75 % of holes wake on every write | 94 % | 99 % | 63 x \|w\| path compares | fixed 63 paths | 0 | A late path is likely past 63 |
| Hash: paths past 63 hashed to a bit (k = 1) | 0 to 2 % | 1-(1-1/63)^(r w): 3 % (r 1, w 2) to 21 % (r 3, w 5), for every hashed path | same | same | as today, all kept paths | grows with N | +150 B | Fine; rate does not fall |
| Bloom, k = 2 bits per path | 0 to 2 % | 12 % (r 1, w 2) to 33 % (r 2, w 3). Worse than k = 1: the test is an intersection, not a membership | same | same | as today | grows with N | +200 B | Fine |
| Bits by template (local bits), recommended | 0 | 0 | 0 | 0, while each template has 63 read paths or fewer; past that, only that template shares its last bit | per template visited, once per refresh: its read paths x \|w\| compares | N paths, plus 63 x 4 B per template | +400 to +900 B | A new branch gets its own table; writes are path sets, so it is exact. `devSwap` makes new tables; the path table only grows |
| Reuse of bits of unmounted readers | 0 | 0 while 63 or fewer paths are live | as today (most paths are live) | as today | plus a re-mask of compiled templates at each mount or free of a template | fixed | +1 KB | Re-mask at each branch mount |
| Hierarchical: block mask, then hole mask | Does not remove the cap by itself; with bits per template it is the same as local bits | | | | | | | |
| Graph coloring at load | 0 if 63 colors fit | low | grows with conflicts | high | O(N^2) at load | N^2 bits | +1.5 KB | Every late branch forces a recolor and a re-mask |

### 5.3 Recommendation: bits by template

| Part | Design |
|---|---|
| Paths | One app-wide table of paths with no cap (ids `u32`) |
| Write sets | Lists of path ids, interned; a handler, subscription, reply and edit set is a `u32` id. The hosts keep the id with a pending reply in place of the `u64` |
| Read bits | Local to an engine template: each template numbers its own read paths, up to 63; holes and slots keep their `u64` masks over that local table |
| At a write | `maskFor(ti)`: the local mask of template `ti` for this write, made the first time a block of `ti` is visited in this refresh (cached by `EPOCH`), from its read paths and the write's path ids. `DEPS`, `KDEPS` and `EDITS` become per template |
| Never wrong | A template with more than 63 read paths shares its last bit, which every write that is not empty sets (today's rule, now per template) |
| `computed` | A changed derive adds its path ids to the write before the pass; the per-template masks see them |

Why this one: it is exact at any N for the app shapes that exist (small templates, since each item, part and branch is a template), it keeps the `u64` in every hole and slot, and its run-time cost is bounded by the templates visited, which the pass visits anyway.

## 6. Step plan

### 6.1 Order against the other work

The boink session's queue: flavors S1 to S5, then `boink dev --host=desktop`, then Q6b M0/M1 (`Html.roc`, `runtime.js`), then animation A4 to A10 (engine, core, boink, web host). The C, H, K and X steps touch the same engine places (blocks, the read mask, subscriptions) and `Html.roc`, so they do not run in parallel with a step that edits the same file.

| Order | Steps | Why here |
|---|---|---|
| 1 | S1 to S5 (in flight) | - |
| 2 | C0 | Read-only; may run in parallel with S |
| 3 | C1, C2 | Engine and core get smaller before A4 builds on them. After S5, so the boink session is free |
| 4 | C3 | After S4 (`flavor.zig` owns the G axis) and before M0/M1 (both change the `Html.roc` export list) |
| 5 | `boink dev --host=desktop`, M0/M1 | As planned |
| 6 | A4, A5 | Leaving blocks and revival change the walk |
| 7 | H0 to H3 | After A5, so the per-template masks cover leaving blocks. May run beside A6 and A7 (boink and core only: no shared file) |
| 8 | A8 to A10 | A9's frame subscription is on the new masks |
| 9 | K0 to K4 | After H: `computed` adds path ids to a write, which H defines |
| 10 | X0 to X3 | After K and A9 (both change subscription handling) |
| any | C4 | When the user decides |
| last | C5 | Docs of each step land with it; C5 is the sweep |

### 6.2 Steps

Gate words: "sizes" is the release wasm of counter, jsbench, TodoMVC, stress, shared and `outer_tpl` (`--opt=size`) against the commit before; "calls" is `scripts/boink-ops-diff.sh`, `scripts/l3-sets.sh` and the hole counts in the e2e tests; "allocs" is `tests/e2e/alloc_limits.txt`; "desktop" is the desktop host build, `scripts/desktop.sh test` (desktop-test), `tests/desktop/alloc_limits.txt` and the `SCHED_CALLS` gate in `scripts/desktop.sh:303`; "DVUI" is `dvui-check`, `dvui-test-engine` and `dvui-test`; "goldens" is `zig build boink-test` (HTML goldens included). [E] marks a step that touches `hostlib/engine` (shared with the desktop and DVUI hosts); [C] one that touches `packages/core`.

| Step | Work | Files | Owner | Gate | Depends on |
|---|---|---|---|---|---|
| C0 | Measure: (a) gates: hole calls, allocs and size of `examples/gates.roc`, `edits.roc`, and probe copies of L3 TodoMVC and stress with `each_eq` in place of their labelled `each`, on the check host and the gates host; desktop-test with `BOINK_ENGINE_GATES=0` and 1 (calls, allocs, host size); (b) the `each_with` slots whose set resolves to all, per example, and the size of apps with and without the fingerprint; (c) DVUI todos hole calls with and without `.quiet()` (no DVUI commit); (d) read paths per app and per template for every example (`readPaths()`); (e) count of `SLOT_KEYED` slots at load over all examples (expect 0) | `.tmp/c0/`, a result table in this doc | manager | A table per item; no committed code | - |
| C1 [E][C] | Remove the `focus_keyed` engine path | `hostlib/engine/compile.zig`, `engine.zig`, `packages/core/Template.roc`, `View.roc` (doc), `TestHost.roc` | boink | `zig build test`; calls and allocs equal; sizes equal or smaller; e2e-web-1, e2e-web-2; desktop; DVUI | C0 (e) |
| C2 [E][C] | Remove the `each_with` fingerprint; an unlabelled `each_with` refreshes all items after a write that reaches it | `packages/core/Lift.roc`, `View.roc`, `TestHost.roc`, `zig/boink/src/gen.zig`, `hostlib/engine/engine.zig`, goldens | boink | New test: an unlabelled `each_with` shows a shared write (fails with the old watch and no fingerprint); `SHARED_BUY_CALLS` and `OUTER_MARK_CALLS` unchanged; calls; allocs; sizes of shared and `outer_tpl` smaller, others equal; goldens (boink version up); e2e-web-1, e2e-web-2; desktop; DVUI | C0 (b) |
| C3 | Gates out of `Html` (`each_eq`, `focus_eq`, `each_policy`), the web G axis and its 2 release bundles, the desktop default `gates=false`; `examples/gates.roc` and `gates_test` go (DVUI keeps `tests/dvui/apps/gates.roc`); the `each_eq` part of `edits.roc`. If C0 (a) finds a win: only `each_policy` goes, and the others are documented as opt-in for "all" writes | `packages/html/Html.roc`, `zig/boink/src/flavor.zig`, `build.zig`, `scripts/release.sh`, `tests/e2e/parts.txt`, examples; `platforms/desktop/host/build.rs`, `scripts/desktop.sh` | boink; desktop (build.rs, desktop.sh) | Shorter export list; default release sizes equal; `tests/boink/flavor/` golden; e2e-web-1, e2e-web-2 (`scripts/e2e-web-parts.sh check`); desktop (host smaller, `SCHED_CALLS` equal or lower); DVUI | C0 (a), S4 |
| C4 [E][C] | If the user allows the DVUI change: `Attr.quiet` goes, `Prop.quiet` becomes the identity (or goes with its uses), `MODE_QUIET` becomes the select mode of `on_select` only, `hint_quiet` goes | `packages/core/Attr.roc`, `Template.roc`, `hostlib/engine/*.zig`, `packages/dvui/Prop.roc`, DVUI apps; desktop adapter hint string | boink; desktop (adapter) | DVUI (hole calls as in C0 (c), or the rise accepted); web and desktop sizes equal or smaller; calls equal; desktop | C0 (c), user decision |
| C5 | Docs: signals doc 4.6 and 4.7 rows (quiet, `focus_keyed`, `each_shared`), `hostlib/engine/README.md` (keyed scope line, limits table), writes doc 3.6 and 5, CHANGELOG | docs | manager | Links and line numbers checked against the tree | C1 to C4 |
| H0 | Probe: a synthetic app with 1,000 places (50 components of 20 fields, a script of 100 writes; `experiments/h0-places/`); hole calls today; a prototype of local bits on a branch; C0 (d) as the input | `experiments/h0-places/`, a branch | boink | Report: synthetic hole calls fall 50 % or more; examples equal; wasm growth 800 B or less. Else stop and report | C0 (d), A5 |
| H1 [E] | Path table with no cap; write sets as interned `u32` ids; the hosts keep the id with a pending reply. Bits still app-wide: no change in behavior | `hostlib/engine/compile.zig`, `engine.zig`, `platforms/web/host/host.zig`; `platforms/desktop/engine/engine.zig` | boink; desktop (adapter) | Calls identical on every scenario; allocs; `compile_html_test.zig`; sizes (growth stated); e2e-web-1, e2e-web-2; desktop; DVUI | H0 |
| H2 [E] | Local read bits per template; `maskFor(ti)` cached per refresh; `DEPS`, `KDEPS`, `EDITS` per template; `verify` per template | `hostlib/engine/compile.zig`, `engine.zig`, `engine_dev_test.zig` | boink | Synthetic app at the H0 number; calls equal or lower; allocs; unit tests: 64 paths in one template, a late branch path, `devSwap` keeps exact masks; sizes within 800 B of C3 (or the rest accepted); e2e-web-1, e2e-web-2; desktop; DVUI | H1 |
| H3 | `boink explain` and the check host report a template past 63 read paths; README stage 2 text | `zig/boink/src/`, `hostlib/engine/README.md` | boink | goldens; boink-lsp-test (hover data unchanged) | H2 |
| K0 | Probe: L3 TodoMVC `left` as a hand-written derive node; size of the node and of `say!` kind 11; calls of a toggle | `experiments/k0-derive/` | boink | Report: toggle calls `left` once; size per app stated | H2 |
| K1 [E][C] | Engine and core: `Sub("derive", ...)` at the root, run at mount and before the pass, kind 11 cut-off, write union, load error for order; check host lines; `View.render` and `TestHost` apply derives; desktop adapter passes kind 11 | `hostlib/engine/*.zig`, `packages/core/{Ctx,View,Template,TestHost}.roc`, `platforms/web/host/`; `platforms/desktop/engine/engine.zig` | boink; desktop (adapter) | New `tests/e2e/derived_test.roc` (a line in `tests/e2e/parts.txt`): calls; a mutant with a too narrow read label fails on the check host; render law; apps with no derive: sizes equal; allocs; e2e-web-1, e2e-web-2; desktop; DVUI | K0 |
| K2 | L3 `Html.computed`; L3 TodoMVC uses it for `left` | `packages/html/Html.roc`, `examples/todomvc/` | boink | TodoMVC calls equal or lower; its 15 tests; size stated | K1 |
| K3 | boink `{@derived x = e}` with its 3 errors; template TodoMVC uses it; `boink explain`; then `Html.memo` goes | `zig/boink/src/{parse,gen,scope}.zig`, goldens, `packages/html/Html.roc`; `zig/boink/src/lsp_analyze.zig` (completion) | boink; desktop (LSP) | goldens (new `tests/boink/derived`, `err_derived_*`); boink-lsp-test (new check fails without the change); calls; e2e-web-1, e2e-web-2 | K2 |
| K4 | Later: a derive in an item (a field of the item) | engine, core, boink | boink | Its own probe | K3 |
| X0 | Probe: templates compiled by `task_of` in `examples/search.roc` over 20 queries; a keyed boink task's write set | `.tmp/x0/` | boink | Report | K1, A9 |
| X1 [E][C] | `View.effect` and `Html.effect` (`Switch` kind 1, key given at mount); `Html.task_of` goes; `View.task_of` becomes `View.effect` for DVUI; `View.load` on `effect` | `packages/core/View.roc`, `packages/html/Html.roc`, `hostlib/engine/engine.zig`, `platforms/web/www/runtime.js`; desktop task start | boink; desktop | One branch template for all keys (E8 counter); `search_test`, `tasks_test`, `debounce_test`; desktop sched seeds and `SCHED_CALLS`; sizes; allocs; DVUI (`Dvui.roc:1445` uses `View.task_of`: its search script must pass unchanged) | X0 |
| X2 | boink `<boink:effect key=...>` replaces `<boink:task key=...>`; the key's read set from boink | `zig/boink/src/gen.zig`, `parse.zig`, goldens; `lsp_analyze.zig` | boink; desktop (LSP) | goldens `m3`; boink-lsp-test; calls of `stress_tpl` equal or lower | X1 |
| X3 | Docs: README "Limits of place tracking" rows for `computed` and `effect`; signals doc E4 note | docs | manager | - | K3, X2 |

## 7. Open questions for the user

| # | Question | Default if no answer |
|---|---|---|
| 1 | C4: may DVUI lose `.quiet()` (one change in `packages/dvui/Prop.roc` and 4 apps, outside the T8 exception)? | Keep `Attr.quiet` as a DVUI-only hint |
| 2 | C3: if C0 finds that gates win only on a root reply, keep `each_eq`/`focus_eq` in `Html`? | Keep them, documented as opt-in for "all" writes |
| 3 | `effect` in templates: is a `writes=` promise on `<boink:effect>` acceptable (templates have no promises today)? | No; task writes stay "all" |
| 4 | `computed` needs the user to declare its field in `Model`. Accept, or look for a boink-owned place? | Accept (no framework type, no free cell) |
| 5 | Size budget for H2: 800 B per app net of the C removals? | 800 B |

## 8. For BOINK_WRITES.md (to paste; not edited here)

Section 10, a new row of the table:

```
| Narrowing methods beside labels (quiet, the `focus_keyed` path, the `each_with` fingerprint, `Html` gates) | Decided 2026-11-24 (the user): consolidate on labels, no signals, no deprecation period. Design and steps C0 to C5, H0 to H3 (a `u64` mask per template, no app-wide cap of 63 paths), K0 to K4 (`computed`), X0 to X3 (`effect`): `docs/BOINK_CONSOLIDATE.md` |
```

Work queue, row 8:

```
| 8 | Consolidate on labels, then `computed` and `effect` (decided 2026-11-24). C0 measures (gates, the fingerprint, quiet in DVUI, read paths per template); C1 to C5 remove the dead `focus_keyed` path, the `each_with` fingerprint and the `Html` gates (if C0 finds no win), and quiet if the user allows the DVUI change; H0 to H3 make the read bits local to a template, so many places stay exact in a `u64`; K0 to K4 `computed` (a derived field of the model with a label and a read set, run before the pass, equality cut-off); X0 to X3 `effect` (`task_of` with one template for all keys and a read set) | `docs/BOINK_CONSOLIDATE.md` 6 | The row of each step | C1, C2: S5; C3: S4; H0: A5; K0: H2; X0: K1, A9 |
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
| C3 | Desktop: gates off changes nothing but size (-4,979 B engine text), so `gates=false` as the desktop default holds. Web: gates win only on wide writes (stress port messages and root list writes: -8 % calls; TodoMVC toggle-all, edits reset: -4 each) and lose on item writes (+1 keys call), with more allocations and +5.7 to 6.7 KB per app. This is the "win" branch of C3: by open question 2's default, `each_eq` and `focus_eq` stay as opt-in for "all" writes and only `each_policy` goes, unless the user chooses removal |
| C4 | `.quiet()` saves 0 calls in DVUI todos: making `Prop.quiet` the identity keeps C0 (c) |
| H0 | Input: the biggest app has 11 read paths (stress_tpl), the biggest template and region 7, no fold. H0 to H3 matter only for apps larger than any example; the synthetic app is the only evidence |
| Base | Measured at `c9c87e7`; `c79d3a5` (S2 to S4) changed the flavor files, not the engine or the forms measured |
