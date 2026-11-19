# Improve A: programming model, reactivity and composition

Date: 2026-11-20. This is a design proposal. Nothing here has been built into the repo.

**Scope.** This document is area A of three. It covers the programming model, reactivity, composition, lenses, the learning curve, Roc idiom fit and silent-failure pitfalls. Styling, widgets and prop typing belong to area B. Effects, tests, tooling, capabilities and the compiler pin belong to area C. Points that cross into B or C get one line in section 9.

**Inputs.**
- `docs/gpu/comparison-terracotta-roc-gui.md` (called "the report" below).
- `README.md`, `docs/ROC_SHPADOINKLE_WITH_SIGNALS.md` (called "signals" below), `docs/gpu/DESIGN.md`.
- `packages/core`, `packages/html`, `packages/dvui`, `platforms/desktop/*.roc`, `platforms/desktop/host/engine/engine.zig`.
- Every app in `examples/`, `examples/desktop/` and `tests/desktop/apps/`.
- Fresh read-only clones in `.tmp/improve-A/rivals/`:
  - Terrocotta: https://github.com/obust/terrocotta at `d497a06`.
  - roc-gui: https://github.com/lukewilliamboswell/roc-gui at `1281c0f`.

**What was verified.** Everything ran capped (`systemd-run … MemoryMax=16G`), with `TMPDIR=.tmp/tmp` and `tools/roc/roc` (nightly-2026-11-18-a520eed).

1. **The copy experiment** (`.tmp/improve-A/exp/eqgate.roc`, `run.sh`, `run2.sh`, results in `results*.txt`) measures what an equality gate costs and whether holding the old list forces a copy (section 1.3).
2. **The filtered-lens experiment** (`.tmp/improve-A/exp2/filt.roc`, `filt2.roc`) shows that the phase-7 positional setter reorders hidden items, and that a keyed merge does not (section 4.1).
3. **Stub copies.** `.tmp/improve-A/stub/` holds copies of `packages/{core,html,dvui}`, `platforms/desktop/*.roc` and `platforms/shpadoinkle/*.roc` with the proposed API added. Every signature in this document is in those stubs, and the stubs pass:
   - `roc test` on core (32 expects, 4 of them new), html (29) and dvui (43).
   - `roc check` on **all 24 web apps** and **all 19 desktop apps and test apps**, unchanged, with `Html.each`/`Html.focus` and `Dvui.each`/`Dvui.focus` gated by `==`. So making the gate the default breaks no app in the repo.
   - `roc check` on the four "after" apps in `.tmp/improve-A/stub/apps/`: `todos_after.roc`, `policy_after.roc`, `pages_after.roc` (with the `Counter.roc` component module) and `lists_after.roc`.
   - `roc check` on a negative test (`neg_each_fn.roc`): a gated `each` over items that hold a function is rejected with a clear message ("This record does not support equality because these fields have types that don't support is_eq: fmt: U64 -> Str").

**Findings made along the way** (each is detailed in its section):
- **F1.** The phase-7 positional filtered setter in `tests/desktop/apps/lists.roc` is not a round trip of core's take/put. For example, `[a(hidden), b, c, d(hidden)]` becomes `abdc` after any effectful handler of item `b`, and every task node in an item starts through that path. No positional setter can be a round trip: the swap-drop-append-swap protocol loses the place of the item. The fix belongs in core (4.1).
- **F2.** Roc's `==` treats `0.0` and `-0.0` as equal, but `to_str` prints them as `"0"` and `"-0"`. An equality gate can therefore keep a stale `"0"`. roc-gui documents the same caveat for its `memo` (1.6).
- **F3.** Holding the old list during a write forces exactly one copy, and only when the write changes that list. Measured cost: 73 µs per write at 10k items and 1.4 ms at 100k. A write that does not touch the list pays nothing (1.3).
- **F4.** `roc check` crashes with SIGSEGV in `boxy_lowering` when one app module has both an alias `Explorer : {..}` and a nominal type `Explorer := [].{..}`. The repro is `.tmp/improve-A/stub/apps/crash_dup_name.roc`; area C owns the compiler list. A method named `view` inside a nominal type in the app module also gives a "duplicate definition" warning against the app's `view` (6.1).
- **F5.** `Dvui` has no `focus_try`, although `Html` has one. Sum-typed page state cannot be written in desktop apps without it (6.3).

---

## 1. Plain handlers correct and cheap: equality-gated `each` and `focus` (report #1)

### 1.1 Problem

A plain handler is always **correct**: a full write refreshes every scope it can reach. It is also O(n × holes) per list. To avoid that cost, an app picks a write mode, and a wrong pick is silent in release builds. Today's desktop todo list (`examples/desktop/todos.roc:36-41, 73-77`):

```roc
Dvui.value_of(|m| m.draft),
# Typing changes no list: the items do not refresh.
Dvui.on_input_at(draft_lens, |v, _| v),
# Adding keeps the other items: only the new one mounts.
Dvui.on_submit_shape(|_, m| add(m)),
...
draft_lens : Lens(Model, Str)
draft_lens = Lens.new(|m| m.draft, |m, f| { ..m, draft: f(m.draft) })
```

How often the write-mode vocabulary appears in `examples/`: `on_input_at` 12, `on_click_at` 14, `on_click_shape` 11, `on_submit_shape` 2, `on_click_list`/`on_list` 4, and `focus_keyed` 20, which is the same kind of promise for scopes. Each of these is a promise that only the check host verifies (signals 4.7).

### 1.2 What the rivals do

- **roc-gui** makes reuse opt-in and comparator-based. From `platform/Elem.roc:84-86`:
  ```roc
  ## Compare saved and incoming child states. True promises equivalent UI and
  ## captured handlers. Keeping the comparison snapshot can require cloning.
  memo : [None, Some((child, child -> Bool))] ?? None,
  ```
  Its apps write `memo: Some(|previous, next| previous == next)` (`examples/review-queue/main.roc:47`). Its docs (`docs/architecture.adoc:424-453`) call the comparator "an explicit behavioral contract": "a false positive violates the application contract". They also warn that "floating-point equality can equate positive and negative zero even when a renderer distinguishes them" (`:437-441`). On copies, `docs/platform-api.adoc:789-808` says: "retaining an old state can force the list to be copied", and recommends its persistent `Index`.
- **Terrocotta** has no incremental state. It re-runs `view`, the layout and the bindings every frame (`docs/architecture.md`, "Runtime").

### 1.3 The copy question, measured

`.tmp/improve-A/exp/eqgate.roc` (`--opt=speed`) simulates one event on a model `{ todos : List({ id, title, done }), draft }`, followed by the refresh decision. It is pure Roc with no host. It runs 5,000 events at n = 1,000 and 1,000 events at n = 10,000. The "add" rows grow the list, so they average over longer lists. Times are µs per event.

| Strategy | What it models | type 1k | toggle 1k | add 1k | type 10k | toggle 10k | add 10k |
|---|---|---|---|---|---|---|---|
| keys | lower bound of today's shape hint: keys hole only | 4 | 3 | 7–10 | 31–33 | 24–40 | 24–29 |
| holes | 2 holes per item, inline field reads, compare with cells | 11–17 | 11 | 53–60 | 112–120 | 120–137 | 162–164 |
| **lifted** | today's plain handler: 2 holes per item called as lifted closures with an env (still a lower bound of the real engine, which also crosses Roc↔Zig per hole) | 49 | 34 | 114 | 293 | 295 | 353 |
| snap | hold the old list, keys, then `==` per kept item | 16–22 | 21–27 | 84–88 | 173–203 | 243–256 | 255–278 |
| **snaplist** | proposed: hold the old list; if `old == new`, skip the list (no keys call); else keys and `==` per kept item | **4** | 25 | 82 | **33** | 247 | 267 |
| fp | fingerprint each item with `Str.inspect`, compare with stored strings | 119–134 | 123 | 394–452 | 1146–1339 | 1174–1271 | 1219–1297 |

**Does holding the old list force a copy?** Yes, but only when the write touches that list. This was measured with `copyonly` against `nocopy` (`run2.sh`); a variant that kept `old` alive only through `.len()` let the optimiser drop the copy, so the measured variant reads an element after the write.

| n | type (list untouched) | toggle one item | append |
|---|---|---|---|
| 10,000 (2,001 events) | 5.1 ms vs 5.4 ms total: **no copy** | 5.5 ms vs 152 ms: **+73 µs per write** | 6.5 ms vs 163 ms: **+78 µs per write** |
| 100,000 (2,001 events) | 18.6 ms vs 23.7 ms: no copy | 23 ms vs 2,799 ms: **+1.4 ms per write** | 18 ms vs 3,289 ms: **+1.6 ms per write** |

Other measurements:
- **List `==` has no pointer shortcut.** Comparing two equal lists costs about 3.3 ns per item (`snaplist` type: 33 µs at 10k), which is cheaper than the keys hole.
- **`Str.inspect` fingerprints are 4 to 10× slower than `==`.** They are rejected.
- **`Hasher` has no way to finish to a number** in this nightly (no `Hasher -> U64`), so hashing items for a fingerprint is not possible either.

**Reading the numbers:**
- **A write that does not touch the list** (the dominant case: typing in a form beside a big list) costs `snaplist` about the same as the keys-only lower bound, and 6 to 9× less than today's plain handler (`lifted`). The gate gives the benefit of `on_input_at` automatically.
- **A write that changes the list** costs about the same as today's plain handler for 2-hole items, at 10k: 247 vs ≥295 µs. With more holes per item (nested `show`, `switch`, `task_of` keys, styles), the gate wins in proportion. At 100k the copy dominates: 1.4 ms per write against ≥3 ms of hole calls.
- **The hints stay useful only for very large lists.** `.quiet()` saves the O(n) compare; `.keeps_items()` saves the copy.

### 1.4 Proposal

A gated scope compares the part before and after a full write with the item type's `==`. Only what changed refreshes.

**Core IR: one new `View` variant and one new hole type** (`stub/packages/core/{Out,View}.roc`):

```roc
## Out: the gate of a scope. Old root, new root, env, depth, and for each new item
## of an `each` the index of its key in the old list (`U64.highest` for a new key).
## One Bool per new item: True when it changed. With no indexes it gives [] when the
## part is equal and [True] when it is not.
Diff(s) : (s, s, List(U64), U64, List(U64) -> List(Bool))

## View: a gated scope (an `Each`, or the part of a `focus_eq` as one scope).
Gate(Out.Diff(s), View(s)),
```

**Core API** (`stub/packages/core/Lift.roc`):

```roc
each_eq : Lens(s, List(a)), (a -> Str), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
each_eq = |lens, key, item| Gate(|old, new, _, _, map| diff_lists(lens.read(old), lens.read(new), map), Lift.each(lens, key, item))

focus_eq : Lens(s, a), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
focus_eq = |lens, child| Gate(|old, new, _, _, _| if lens.read(old) == lens.read(new) [] else [Bool.True], Lift.focus(lens, child))
```

**Frontends.**
- **`Dvui`** is unreleased, so its default changes now:
  - `Dvui.each` and `Dvui.focus` become gated (they carry the `where [a.is_eq : …]` clause).
  - `Dvui.each_any` and `Dvui.focus_any` are the ungated versions, for parts that hold functions.
- **`Html`** gets `each_eq`/`focus_eq` now and switches its defaults at the next breaking release. The stub shows that the switch breaks none of the 24 web apps.

**Lowering** (`stub/packages/core/Template.roc`):
- A gate is op code 9 with `n` 2, followed by its child.
- `Template.Op` gets one more box, `diff : Box((Template.Pair(s) -> List(Bool)))`, where `Pair(s) : { old : Box(s), new : Box(s), env : List(U64), map : List(U64) }`.
- Lifting is one more case: `lift_diff` reads the part in the old and the new model with the same env.

**Host rule.** This is the change to `engine.zig` `reconcile`; the web block host's `host.zig` gets the same patch, since the engine is a line-by-line fork of it.
1. **Keep the old model.** When the compiled view has a gate and the write is full (not quiet or shape), the host keeps the model from before the write: `keepBefore()`, the `BEFORE` box that `engine.zig:715-733` already has. This applies to handlers and to the scheduler's task writes.
2. **Gated `each`, block env unchanged in this refresh:**
   - Call `diff(old, new, env, [])`. If the result is `[]`, the list is unchanged: return without calling keys, reconciling or refreshing.
   - Otherwise call keys, plan, and pass `map[k] = plan.m4n[k]` (`U64.highest` for a new key) to `diff`. Refresh a kept item only when its mask bit is set, or when it is the origin item (`hot`, as today). New items mount as today.
3. **Gated `focus`:** a one-child scope, like `Keyed`. Refresh it only when `diff(old, new, env, [])` is not `[]`.
4. **Fallbacks:** quiet and shape writes keep today's rule and keep no snapshot. A block whose env changed in this refresh (its enclosing item moved) is refreshed as today, because the gate reads the old part with the new env.
5. **Debug checks:** `verify()` runs after a refresh that skipped an item by its gate, as it already does after a shape skip. The render-law check already catches any wrong skip.
6. **`TestHost`** applies the same rule in pure Roc. It has the old model (`h.model`) for free.

**Before and after** (`stub/apps/todos_after.roc`, type-checked):

```roc
# before (todos.roc)
Dvui.on_input_at(draft_lens, |v, _| v),
Dvui.on_submit_shape(|_, m| add(m)),
draft_lens = Lens.new(|m| m.draft, |m, f| { ..m, draft: f(m.draft) })

# after: plain handlers, no draft lens
Dvui.on_input(|v, m| { ..m, draft: v }),
Dvui.on_submit(|_, m| add(m)),
Dvui.scroll(Vertical, [Dvui.height(Fill)], [Dvui.each(visible, |t| t.id, item)]),
```

### 1.5 Cost

**Runtime:**
- A full write keeps one extra reference to the old model.
- The copy happens only for what the write changes in place: the root record, plus each written list or string. That is 73 µs per written 10k list and 1.4 ms per written 100k list.
- One `==` per gated list, plus one `==` per kept item when the list changed.
- An unchanged list does not call its keys hole: a net saving on every keystroke.

**Size:**
- One more box field in every `Template.Op` (one pointer per op, plus one stub box).
- One `diff` closure and one `is_eq` specialisation per gated item type. This is likely 1 to 3 KB of wasm per item type at `--opt=size` (unmeasured; the size tables in signals 7.2 need a row).

**Complexity:** about 60 lines of Zig in each host, 40 lines of Roc in core, and the matching rule in `TestHost`.

### 1.6 Compatibility, risk

**Compatibility:**
- The change is additive in core.
- The gated `Dvui` defaults compile every desktop app and test app.
- `Html` keeps its names until a major version.
- Static render and SSR/hydration are unchanged (`View.render` treats `Gate` as its child).

**Risks:**
1. **Signed zero (F2).** An item that differs only in `0.0`/`-0.0` keeps its old text. Document it, as roc-gui does. A part where this matters uses `each_any`.
2. **The copy on 100k lists.** 1.4 ms per write is well within a frame, but a task that writes a big list 1,000 times in one frame copies it each time. Coalescing gate snapshots per frame turn is a later optimisation.
3. **Gating is v1-only at the top level.** Gates inside moved items fall back to today's behaviour.

**No stale-snapshot problem.** roc-gui needs "ancestor memo invalidation" for `A -> B -> A` (`docs/architecture.adoc:446-449`), because it keeps snapshots across events. Our snapshot lives for one write only.

**Recommendation: do now (P1).** Do it with the desktop window work, before `Dvui` is released. Measure wasm size before switching the `Html` defaults.

---

## 2. Write modes become optional hints (follows from 1)

### 2.1 Problem

Six handler variants per event (`on_X`, `on_X_at`, `on_X_shape`, `on_X_list`, `on_X_remove`, `on_select`) multiply the vocabulary. In `Dvui` they are `on_click`, `on_click_shape`, `on_input_at`, `on_submit_shape` and so on (DESIGN 4.9). A wrong hint leaves the UI stale in release builds.

### 2.2 Proposal

With section 1, the plain handler is the one to teach. The two remaining hints become **methods on `Attr`**: one modifier each instead of one variant per event. `Attr` is a nominal core type, so static dispatch works on any handler (`stub/packages/core/Attr.roc`):

```roc
Attr(s) := [ ... ].{
	quiet : Attr(s) -> Attr(s)          # mode bit 2: writes no list an `each` shows
	quiet = |a| with_mode(a, 2)
	keeps_items : Attr(s) -> Attr(s)    # mode bit 4: changes no kept item
	keeps_items = |a| with_mode(a, 4)
}
```

Usage, type-checked in `todos_after.roc`:

```roc
Dvui.on_input(|v, m| { ..m, draft: v }).quiet()        # only for 100k-row lists
```

Vocabulary changes:
- `on_input_at(lens, f)` is `on_input(|v, m| lens.modify(m, |a| f(v, a))).quiet()`.
- `on_click_shape(f)` is `on_click(f).keeps_items()`.
- In `Dvui`, drop the `_at` and `_shape` variants from the documented vocabulary now (`Dvui` is unreleased). In `Html`, keep them as deprecated aliases.
- `on_click_remove` stays: it is an item action, not a mode.
- `on_click_list` stays as an advanced item action (with section 1, it refreshes only the changed items).

**Hint safety in release builds.** A wrong `.quiet()`/`.keeps_items()` is still silent outside the check host. A cheap release check: on every 64th hinted write, run the gate compare that the hint skipped, and print one `broken promise` line to stderr when it fails. The cost is about 1/64 of a compare. See 7.

**Cost:** about zero (two small functions); `with_mode` replaces the per-event variants. **Compatibility:** additive; `Html` keeps the old names. **Risk:** low. **Recommendation: do now with 1 (P1, same change).**

---

## 3. Child proposes, parent decides: `focus_policy`, `each_policy` (report smaller #2)

### 3.1 Problem

A child scope can write only what its lens reaches. Three common needs therefore force the child to be typed on the whole model, or force a `with_shared` lens that reaches both parts:
- a parent that validates or clamps a child's change (a review card, a form section);
- a child that asks for something only the parent can do (open a file in the editor);
- a parent that keeps a summary up to date.

Terrocotta's IDE shows the need. `examples/ide/App.roc:3-5`: "Feature modules keep their own state and emit local actions. This module is the integration boundary which routes those actions between siblings; for example, an Explorer OpenFile action becomes an Editor message." It does this with a typed outbox, `update : Model, Msg -> { model : Model, action : [NoAction, Run(Command)] }` (`ui/CommandPalette.roc:46`), routed by hand in `App.roc:100-107`.

### 3.2 What roc-gui does

- `platform/Action.roc:48-51`: `delegate` is documented as "Propose a child state to the nearest translation's parent policy. The policy may accept, revise, or reject the whole proposed change."
- `Elem.roc:82` declares `on_delegate : parent -> Action(parent) ?? Action.update`.
- `keyed_col` passes the key: `on_delegate : parent, Key -> Action(parent)`.
- `examples/review-queue/main.roc:71-82`: `accept_or_archive` accepts small values, clamps negative ones, vetoes with `Action.none()`, or starts a parent task.
- `examples/observatory/Observatory.roc:392-404` routes requests up through a request field: `ask = |state, request| Gui.Action.delegate({ ..state, request: Some(request) })`. The `forward` policy passes requests on to the root, and `fulfil` performs them there.

A veto in roc-gui is possible because it keeps the old parent, which is the snapshot cost that its own docs warn about.

### 3.3 Proposal

The policy is an in-place after-hook on every write from inside the child: a handler, a reply or a task write (all three lift through `z.over`). It makes no copy (`stub/packages/core/Lift.roc`, re-exported by `Dvui`):

```roc
## `focus` with a parent policy: after every write from inside the child, the
## parent part runs `policy` on the result (derive, clamp, revise, route a request,
## reset a draft to its committed value). In place.
focus_policy : Lens(s, a), (s -> s), View(a) -> View(s)

## `each` with a parent policy: `policy(key, parent)` after every write from inside
## the item with that key, also its removal. The policy may change other items, so
## the list is gated and the host compares all kept items after an item write too.
each_policy : Lens(s, List(a)), (a -> Str), (Str, s -> s), View(a) -> View(s) where [a.is_eq : a, a -> Bool]
```

**Veto without a copy.** Keep a committed value beside the draft, and let the policy reset the draft. The stub's expect `Lift.roc` "policy … veto" checks this with `TestHost` (`fire_on`, then `lawful()`).

**`each_policy` must break one engine invariant safely.** Rule 4.6 skips the other items after an item write ("an item reads only its own item"). A policy can write sibling items, so `each_policy` is always gated: after an item write, the host diffs all kept items instead of refreshing only the writer. An ungated version would be silently stale, which is why it has the `where` clause.

**After** (`stub/apps/policy_after.roc`, type-checked):

```roc
Dvui.focus_policy(card_lens, review, card_view),
Dvui.focus_policy(explorer_lens, open_in_editor, Explorer.panel),

review : Model -> Model
review = |m|
	if m.card.draft < 0 {
		{ ..m, card: { ..m.card, draft: 0 }, accepted: 0 }
	} else if m.card.draft <= 2 {
		{ ..m, accepted: m.card.draft }
	} else {
		{ ..m, card: { ..m.card, draft: m.accepted } }      # veto: back to the accepted value
	}

# the explorer writes only its own `open : [None, Open(Str)]`; the parent routes it
open_in_editor : Model -> Model
open_in_editor = |m|
	match m.explorer.open {
		Open(path) => { ..m, explorer: { ..m.explorer, open: None }, editor: { tabs: m.editor.tabs.append(path), active: path } }
		None => m
	}

Dvui.each_policy(rows_lens, |r| r.path, |key, m| { ..m, opened: m.opened.append(key) }, row_view)
```

**Rejected alternatives:**
- **A "decide before" policy `(s, a -> s)`** that sees the old parent and the proposed part. It allows a true veto, but it copies the part on every event (the get-then-set problem, signals 4.8).
- **A typed outbox `View(Lift.Ask(a, e))`**, with `Lift.Ask` built like `Lift.Sel` and handlers `|p| p.map(f).ask(Open(path))`. It is type-safer than a request field, but it also copies the part per event and adds one more concept. Revisit it if request fields prove error-prone.

**Cost:** one closure call per write in the scope; one lift instance per part type, like `focus`. **Compatibility:** additive in core, `Html` and `Dvui`. **Risk:** a policy that is not idempotent can double-apply if the host replays a write; nothing replays today. **Recommendation: do now (P2).** Document the request-field pattern with it.

---

## 4. Lenses: laws, positional take/put, `Lens.filtered`, `find`, `case`, `lawful` (report smaller #3)

### 4.1 Problem and finding F1

DESIGN.md's phase 7 notes: "a filtered lens over an `each` must round-trip the core's `take!`/`put` of an item for effectful (`With`) handlers (swap to the end, drop, append, swap back); a 'put back by id' setter loses the item. The test app's lens fills the visible places in order." `tests/desktop/apps/lists.roc:86-106` needs a 20-line positional setter for this.

**F1: that setter is not a round trip.** `.tmp/improve-A/exp2/filt.roc` replays `Lift.item_take` then `item_put` through it:

```
abcd  (a, d hidden)   take/put of visible 0 or 1: old setter gives abdc   (d jumps before c)
bxcdy (x, d, y hidden) take/put of visible 0 or 1: old setter gives bxdyc
```

A "better" positional setter, with extras inserted after the last visible place, fixes those cases but breaks `abcde` (it gives `abced`). **No stateless setter can round-trip the protocol.** Once the item is swapped to the last visible place and dropped, the lens has lost which hidden items surrounded it.

This is not academic. Every task node in an item (`Dvui.task("row", …)` in `lists.roc:71`) starts through a `With` handler, and so through take/put. So any filtered list whose items have tasks reorders hidden items whenever a hidden item follows the last visible one.

### 4.2 What the rivals do

- **roc-gui** has no general lenses. Its `try_translate` takes `get : parent -> Try(child, [Removed])` and `set : parent, child -> Try(parent, [Removed])`, keyed per item (`Elem.roc:95-112`). Its docs say: "Resolve a stable application identity against the latest state; do not capture a render-time row index" (`docs/platform-api.adoc:761-763`).
- **Terrocotta** addresses list children by index (`TodoMessage(index, todo_msg)`, `examples/todos.roc:124`).

### 4.3 Proposal

1. **Core change: positional take and put** (`stub/packages/core/Lift.roc`, `item_read`/`item_write`). For an effectful item handler, the item stays in its place: read it, run the handler, write it back with `update_at`.
   - The list never changes length or order through the lens, so **any lawful lens round-trips**.
   - Cost: the item is shared during the handler, so a handler that changes the item copies one record (shallow), not the list.
   - Effectful item handlers are rare and usually return the item unchanged (task starters, `ctx.after!`); those copy nothing.
   - This replaces `item_take`/`item_put` in `each`, `each_sel` and `each_with`.

2. **Document the lens laws.** Add them to `Lens.roc`'s module doc and to signals 4.7:

   | Law | Statement | Needed by |
   |---|---|---|
   | get-over | `lens.read(lens.modify(s, f)) == f(lens.read(s))` | every hole reads what a handler wrote |
   | over-identity | `lens.modify(s, \|a\| a) == s` | a scope that writes nothing changes nothing |
   | over-over | `lens.modify(lens.modify(s, f), g) == lens.modify(s, \|a\| g(f(a)))` | replies and task writes compose |
   | in place | `over` passes `f` a part that is unique when `s` is (never get-then-set) | performance only (signals 4.8) |
   | filtered lenses | get-over holds for writes that keep the filter true of kept items; an item that stops matching leaves the view (intended) | `Lens.filtered` |

3. **New `Lens` functions**, type-checked and tested in the stub's `Lens.roc` (6 expects):

   ```roc
   ## The visible items: a write merges the new visible list back by key. Hidden
   ## items keep their places, a gone key leaves its place, kept places take the kept
   ## items in their new order, a new item goes right after its predecessor.
   filtered : Lens(s, List(a)), (s, a -> Bool), (a -> Str) -> Lens(s, List(a))

   ## The first item matching `p`: a stable alternative to an index lens for `Io.focus` (R18).
   find : (a -> Bool) -> Lens(List(a), Try(a, [Missing]))

   ## One case of a tag union (a prism), for `focus_try`. `split` takes it apart without a copy.
   case : (s -> [Is(a), Isnt(s)]), (a -> s) -> Lens(s, Try(a, [Other]))

   ## Replace the part (a set; in place only when nothing else holds the old part).
   put : Lens(s, a), s, a -> s

   ## The laws on one sample, for an `expect`.
   lawful : Lens(s, a), s, (a -> a) -> Bool where [s.is_eq : s, s -> Bool, a.is_eq : a, a -> Bool]
   ```

   `filt2.roc` compares the keyed merge with the positional setter: edits are equal; removals keep hidden order (`acde` where positional gives `aced`); appends land after the last visible item. Reorders inside the view (reverse) are equal.

**Before and after** (`stub/apps/lists_after.roc`):

```roc
# before: 20 lines of positional setter, a comment explaining the take/put contract
visible_lens = Lens.new(visible, |m, f| { after = f(visible(m)) ... st.out.concat(st.rest) })

# after
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })
visible_lens = Lens.filtered(items_lens, |m, i| shown(m.filter, i), |i| i.id)
```

**Cost:** `filtered` is O(n) per write; any filtered setter is. The positional take/put adds one shallow item copy per item-changing effectful handler. **Compatibility:** additive; the take/put change is internal and keeps every `CtxTyping` and `TestHost` test meaning. **Risk:** `filtered` keys must be unique, as for `each`. **Recommendation: do now (P1).** Fix take/put before anyone writes a filtered `each` with tasks. Ship `filtered`, `find`, `case` and `lawful` with the laws (P2).

---

## 5. The learning curve: concept map and a first-hour path

### 5.1 Problem

The report counts about 20 concepts against Terrocotta's 8 and roc-gui's 12. Most are optional, but the docs and examples introduce them early. For example, `todos.roc` shows `on_input_at` and `on_submit_shape` in a first example.

### 5.2 Concept map: what happens to each concept

| # | Concept today | Needed for | After area A | After area C (one line) |
|---|---|---|---|---|
| 1 | `View` value built once; the render law | first hour | keep (one sentence: "the view is a value; holes read the model") | |
| 2 | holes `text_of`, `*_of` | first hour | keep | |
| 3 | handlers `on_*` as `s -> s` | first hour | keep: **the** way to write | |
| 4 | `Lens.new` and writing a lens | first hour | keep; laws documented; `filtered`/`find`/`case` remove the hard ones | |
| 5 | `each` and a key | first hour | keep; gated: always cheap | |
| 6 | `focus` | real app | keep; gated: **replaces `focus_keyed`** | |
| 7 | `show`, `switch` | first hour | keep; add `switch_on` for tags (6.3) | |
| 8 | write modes `_at`, `_shape`, `_list`, `on_select` | — | **merged** into plain handlers; two hint methods in an advanced page | |
| 9 | `focus_keyed` | — | **removed** (gated `focus`) | |
| 10 | `each_sel` and `Sel` | advanced | keep: a selection refreshes 2 items, and the gate cannot do that (items do not read the selection) | |
| 11 | shared state: `Shared`, `focus_with`/`each_with`/`focus_shared`/`each_shared`, composables `In(q, r)` | real app | keep `focus_with`/`each_with` and composables; `_shared` forms as sugar in the same doc page | |
| 12 | `focus_try` | real app | keep; add to `Dvui`; pairs with `Lens.case` | |
| 13 | parent policy | real app | **new** (3); replaces "pass a wider lens" | |
| 14 | `Ctx` and reply effects | real app | | merged into tasks (report #4) |
| 15 | `Io` tasks | real app | | first effect concept |
| 16 | `task`, `task_of`, `load`, `Remote` | first hour (`load`) | | |
| 17 | `Task.spawn!/scope!/all!/race!/timeout!` | advanced | | |
| 18 | `defer!`, `when!`, `latest!`, `cancel!` | advanced | | |
| 19 | promises: capture, quiet, shape, keys, lens round trip | — | only "keys are unique" stays a rule; quiet/shape become checked hints; the lens round trip is gone (4) | capture goes with replies |
| 20 | ownership table, R1–R18 | — | | user-facing: R1, R3, R6, R8, R12; the rest is host contract |

**Counts after A and C:**

| Stage | Concepts | Terrocotta | roc-gui |
|---|---|---|---|
| First hour | 9: View, holes, handlers, Lens, `each`, `show`/`switch`, `focus`, `load`/`Remote`, `Io` | 8 | 12 |
| Real app | 13 | | |
| Rules to remember | 1 ("keys are unique") | | |

### 5.3 First-hour path for the docs

Each step adds at most two ideas. Each step is one runnable `examples/desktop/` file:

1. **Counter.** `View`, `text_of`, `on_click`. "A handler is a function from the old model to the new one."
2. **Form.** `text_input` with `value_of` and `on_input`, `show`, `disabled_of`. Plain handlers only.
3. **List.** A `List(Todo)` model, `Lens.new`, `each(lens, key, item)`, an item `View(Todo)` with `on_toggle(|b, t| { ..t, done: b })` and `on_click_remove({})`. "The item never knows its index." This is the strongest contrast with both rivals (report 2.2).
4. **Component.** A module `Counter :: [].{ Model, init, inc, view }` used twice with `focus` (`stub/apps/Counter.roc` and `pages_after.roc`). This is roc-gui's own progression ("Begin by splitting a large render function into ordinary helper functions. Introduce a translation when…", `docs/platform-api.adoc:709-712`).
5. **Load data.** `load(|m| m.query, hits_lens, search!)` with `Remote`, and `io.get_text!` (`search.roc`).

After that, the "next hour" page covers `task`/`task_of`, `Task.scope!`, `each_sel`, shared composables, policies and the hint methods.

**Recommendation: do now (P1, docs only).** Reorder README and `examples/desktop` around this path, and strip hints from the beginner examples (`todos.roc`).

---

## 6. Roc idiom fit

### 6.1 Component packaging: nominal namespaces

**Terrocotta's convention** (`examples/todos.roc:19-31`):

```roc
Todo := {}.{
	Message : [Toggle, Delete]
	Model : { title : Str, done : Bool }
	update : Model, Message -> Model
	view : Model -> View(Message)
}
```

**Ours today:** `examples/shared/Auth.roc` and `Cart.roc` are composables (`Auth :: [].{ State, In(q, r), init, log_in, badge, toggle }`), but the docs name no convention for a component with its own state.

**Proposal** (convention and docs, no code). A component is a type module `Name :: [].{ Model, init, view : View(Name.Model), <actions> }`, used with `focus`/`each`. The parent never routes messages. Shared-state components keep the `In(q, r)` form. Type-checked in `stub/apps/Counter.roc`:

```roc
Counter :: [].{
	Model : { label : Str, count : I64 }
	init : Str -> Counter.Model
	inc : Counter.Model -> Counter.Model
	view : View(Counter.Model)
	view = Dvui.row([Dvui.gap(4)], [ ..., Dvui.button([Dvui.on_click(Counter.inc)], [Dvui.text("+")]) ])
}
# parent: Dvui.focus(Lens.new(|c| c.left, |c, f| { ..c, left: f(c.left) }), Counter.view)
```

Actions are plain functions (`Counter.inc`), so they are unit-testable with `expect` without a view. That is Terrocotta's testability strength (report 5), and we get it without `Msg`.

**Two traps to document (F4):**
- A namespace declared inside the **app** module with a method named `view` gives a "duplicate definition" warning against the app's `view`. Put components in their own module.
- An alias and a nominal type with the same name in one module crash `roc check` (SIGSEGV in `boxy_lowering`). This goes to area C's compiler list.

**Recommendation: do now (P2, docs and examples).**

### 6.2 Static dispatch on our types

What already reads well: `lens.compose(inner)`, `lens.read(m)`, `lens.modify(m, f)`, `w.selected()` on `Lift.Sel`.

What to add:
- `Attr.quiet`/`Attr.keeps_items` (2): `on_input(…).quiet()`.
- `Lens.filtered`/`find`/`case`/`put`/`lawful` (4), usable as `items.filtered(shown, key)` because `Lens` is nominal.

**Not proposed:** methods on `View` such as `item.each(lens, key)`. `Lens` and `View` cannot import each other (a module cycle), and argument-first dispatch reads worse for views.

### 6.3 Tag-union state: `switch_on`, `Lens.case`, and `Dvui.focus_try` (F5)

**Problem.** `switch(|m| m.filter, |f| …)` keys on a `Str`: a typo in a key is silent. Page state as a tag union, as in Terrocotta's tutorial (`examples/tutorial/App.roc:14-20`: `Page : [PageLayout(Layout.Model), PageText(Text.Model), …]`), needs a hand-written lens per case. And `Dvui` has no `focus_try`.

**Proposal** (`stub/packages/core/View.roc`, `Lens.roc`, `Dvui.roc`):

```roc
switch_on : (s -> k), List(k), (k -> View(s)) -> View(s) where [k.is_eq : k, k -> Bool]
Lens.case : (s -> [Is(a), Isnt(s)]), (a -> s) -> Lens(s, Try(a, [Other]))
Dvui.focus_try : Lens(s, Try(a, e)), View(a) -> View(s)
```

`pages_after.roc`, type-checked:

```roc
Page : [Home, Counters({ left : Counter.Model, right : Counter.Model }), About(Str)]

Dvui.switch_on(page_id, [HomeId, CountersId, AboutId], page_view),

page_view = |id|
	match id {
		HomeId => Dvui.label([], [Dvui.text("Welcome")])
		CountersId =>
			Dvui.focus_try(
				page_lens.compose(Lens.case(|p| match p { Counters(c) => Is(c), other => Isnt(other) }, |c| Counters(c))),
				Dvui.column([], [Dvui.focus(left_lens, Counter.view), Dvui.focus(right_lens, Counter.view)]),
			)
		AboutId => Dvui.label([], [Dvui.text("About")])
	}
```

**Limits of the design:**
- `switch_on` keys by the index in `cases`. A value missing from `cases` renders nothing; the check host should report it.
- A tag constructor is not a function value in this compiler (`Settings` alone is a type error), so `wrap` is `|c| Counters(c)`.

**Recommendation: `Dvui.focus_try` now (P1, a one-line omission); `switch_on` and `Lens.case` P3.**

### 6.4 Shared-state ergonomics

Our composables (`Auth.In(q, r) : { shared : { auth : Auth.State, ..q }, ..r }`) are idiomatic, row-polymorphic Roc, and neither rival has an equivalent. Both rivals "pass it down by hand" (report 1). Two irritations remain:
- **`{ ..p, local: { ..p.local, note: v } }` in `Shared` parts** (`examples/shared/app.roc`). Proposal: plain helpers `Lens.map_local : Lens.Shared(a, b), (a -> a) -> Lens.Shared(a, b)` and `map_shared`. Making `Shared` nominal would give methods, but it would stop composables from matching on the structural `shared` field, so it is not worth it.
- **`each_shared` refreshes all items on any shared change through a `Str.inspect` fingerprint.** Measured at about 120 ns per todo-sized record, this is fine for small shared records. After section 1, it can use the gate's `==` on the shared part instead.

**Recommendation: P3.**

### 6.5 Smaller idiom points

- **Examples spell `Bool.True`/`Bool.False`.** Plain `True`/`False` are valid in this compiler. Switch the examples (P3, cosmetic).
- **`init! : Str, Ctx(Model) => Model` makes most apps write `|_args, _ctx|`.** This belongs to area C (report #4).

---

## 7. Silent-failure pitfalls: what becomes a compile error or a loud check

| Pitfall today | Where it fails now | Proposal | Becomes |
|---|---|---|---|
| A wrong "quiet" or "shape" write mode | check host only; stale UI in release | 1+2: plain handlers are cheap; hints are rare methods; release builds verify every 64th hinted write and print one `broken promise` line | rare, and loud in release |
| `focus_keyed` with overlapping lenses | check host only | gated `focus` replaces it | gone |
| A filtered or custom lens that breaks take/put (F1) | nowhere: hidden items reorder silently | positional take/put in core (4); `Lens.lawful` for expects | gone |
| Index lens in `Io.focus` writes the wrong row after a removal (R18) | nowhere | `Lens.find(\|t\| t.id == id)` | avoidable by API |
| A gated item type with a function inside | — | `where [a.is_eq]` | **compile error** with a clear message (verified, `neg_each_fn.roc`) |
| `on_click_remove`, `on_click_list` or `on_select` outside an `each`/`each_sel` (`Template.roc`: "outside an `each` … does nothing") | silently a no-op | report at template lowering: one stderr line at startup in every build (static, zero runtime cost) | loud at startup |
| `on_list` in an `each_sel`/`each_shared` item | `crash` at view build | keep the crash, but name the item view in the message | loud (already) |
| Duplicate `each` keys | check host only | release builds print one line per slot the first time a duplicate is seen (the reconcile already has the key table) | loud in release |
| A string `switch` key typo | silent: an empty branch | `switch_on` over a tag union | type-checked |
| Model capture in a `Ctx` reply (`\|r\| \|s\| … m …`) | check host only; performance only | tasks first (area C #4) removes most reply closures | rarer |
| Signed zero under a gate (F2) | silent | document; `each_any` for parts where `-0` matters | documented |
| Policy writing sibling items (3) | would be silent if ungated | `each_policy` requires `is_eq` and diffs all kept items | prevented by type |

Item 7 as a whole: **P2.** Do the lowering-time line and the release key-duplicate line together; together they are under 50 lines of Zig.

---

## 8. More from the rivals, and smaller ideas

| Idea | Rival source | Our answer | Recommendation |
|---|---|---|---|
| Opt-in `memo` comparator per boundary | roc-gui `Elem.roc:84-86`, `examples/observatory/View.roc:25-40` (custom `same` over a few fields) | The gate (1) is automatic and exact. For a derived display (a chart, a summary), a later `View.memo : (s -> k), View(k) -> View(s) where [k.is_eq …]` is read-only. Its child is lowered once, and the lowering reports any handler inside it, because a write through a read-only projection would be lost | later (P4) |
| Persistent `Index`/`KeyedSeq` to bound snapshot copies | roc-gui `docs/platform-api.adoc:789-808`, `platform/KeyedSeq.roc` | Only 100k-plus lists need it under the gate; the hints cover them. A keyed edit log (`KeyedSeq`) is signals 4.6's rejected option 3, and the gate makes it unnecessary | no (revisit if 100k+ lists appear) |
| `Action.none()` / `refresh()` | roc-gui `Action.roc:33-41` | Returning `m` unchanged costs one gate compare after 1; no API needed | no |
| A child removal that rejects a pending write (`Err(Removed)`) | roc-gui `TryTranslateConfig`, `Elem.roc:89-112` | Already ours: a write for a freed part is dropped (R3, R6, R7) | — |
| Request-to-root routing (`ask`/`forward`/`fulfil`) | roc-gui `examples/observatory/Observatory.roc:392-414`, `:881` | `focus_policy` with a request field (3); document the pattern | with 3 |
| Typed outbox `{ model, action }` | Terrocotta `ui/CommandPalette.roc:46`, `App.roc:100-122` | Request field plus policy; `Lift.Ask(a, e)` only if needed (3.3) | later |
| `Element.map` over messages | Terrocotta `docs/architecture.md:117-175` | Not needed: lenses lift writes; our lift runs once at build, theirs every frame | no |
| Index-addressed and `Auto` ids by sibling order | Terrocotta `package/Identity.roc:44` (`Auto => hash_u64(child_offset, parent)`) | Our keyed `each` and keyed host state avoid the "focus jumps to another element" class | no (ours is better) |
| Focus by data (`request_focus(elem, serial)`) | roc-gui `Gui.roc` | A view-level focus request keyed by the model (`focus_when : (s -> Str) -> Attr(s)`). Cross-cuts area B (widgets) | hand to B |
| Unit-testable `update` | Terrocotta (about 80 `expect`s in its IDE) | Name non-trivial handlers as top-level functions (`add`, `review`) and test them with `expect`; components expose actions (6.1) | docs (P2) |
| Composable boundary lifetimes (`translate_with` keys) | roc-gui | Ours: the block is the lifetime, with keys from `each` and `focus_keyed`. After 1, `focus` has no key; lifetime stays per block. Nothing lost | — |

---

## 9. Cross-cutting notes for areas B and C (one line each)

- **B:** `Attr(s, w)` phantom typing (report #2) and the `.quiet()`/`.keeps_items()` methods both live on `Attr`. Design them together; with a phantom, the methods keep `w`.
- **B:** focus-by-data (`focus_when`) and `Dvui.focus_try` parity with `Html`.
- **C:** tasks-first effects (report #4) removes the `Ctx` reply closures that are the main source of model capture. "Write a pending state, then run a task" pairs naturally with policies (3).
- **C:** the compiler crash F4 (alias and nominal type with the same name: `roc check` SIGSEGV in `boxy_lowering`), repro in `.tmp/improve-A/stub/apps/crash_dup_name.roc`.
- **C:** check-host loudness (7) depends on debug/release build modes and the runner. The "every 64th hinted write" release check needs a host flag.
- **C:** the `TestHost` gate rule (1.4) keeps `evals` meaningful for app tests. The engine script's `expect calls` numbers change for every gated app and need re-baselining.

---

## 10. Ranked list

Priorities: P1 do now (before the `Dvui` API is released or with phase 14–17), P2 do next, P3 when convenient, P4 later or only on demand.

| Rank | Item | Section | Kind | Cost | Compatibility | Risk | Recommendation |
|---|---|---|---|---|---|---|---|
| 1 | Equality-gated `each` and `focus` (`Gate`, `Out.Diff`, `each_eq`/`focus_eq`; gated `Dvui` defaults) | 1 | core, both hosts, `TestHost` | M: about 60 lines of Zig per host, 40 lines of Roc; one Op box; one copy per written list per full write (73 µs at 10k) | additive; all 24 web and 19 desktop apps compile with gated defaults | signed zero (F2); 100k-list copies | **do now, P1** |
| 2 | Positional take/put in core (fixes F1); lens laws documented | 4.3 (1, 2) | core | S: one shallow item copy per item-changing effectful handler | internal | low | **do now, P1** |
| 3 | Write modes become hints: `Attr.quiet`/`keeps_items`; drop `_at`/`_shape` from the `Dvui` vocabulary | 2 | core, `Dvui` docs | S | additive; `Html` keeps aliases | low | **do now with 1, P1** |
| 4 | `Dvui.focus_try` (F5) | 6.3 | `Dvui` | XS | additive | none | **do now, P1** |
| 5 | First-hour path and concept map in docs; beginner examples without hints | 5 | docs, examples | S | none | none | **do now, P1** |
| 6 | `focus_policy` / `each_policy` (child proposes, parent decides) plus the request-field pattern | 3 | core, `Html`, `Dvui` | S: one closure call per write | additive | low | **next, P2** |
| 7 | `Lens.filtered` (keyed merge), `find`, `put`, `lawful` | 4.3 (3) | core | S: O(n) per filtered write | additive | keys must be unique | **next, P2** |
| 8 | Loud checks: misplaced item actions at lowering; duplicate keys and sampled hint verification in release | 7 | hosts | S: under 50 lines of Zig | none | low | **next, P2** |
| 9 | Component convention (`Name :: [].{ Model, init, view, actions }`), named handlers for `expect` | 6.1, 8 | docs, examples | XS | none | F4 traps (documented) | **next, P2** |
| 10 | `switch_on` and `Lens.case` for tag-union state | 6.3 | core, `Dvui`, `Html` | S | additive | a value missing from `cases` | P3 |
| 11 | `Lens.map_local`/`map_shared`; `each_shared` via the gate instead of `Str.inspect` | 6.4 | core | XS | additive | none | P3 |
| 12 | `True`/`False` instead of `Bool.True` in examples | 6.5 | examples | XS | none | none | P3 |
| 13 | Read-only `View.memo` for derived displays | 8 | core | S | additive | handlers inside must be reported | P4 |
| 14 | Typed outbox `Lift.Ask(a, e)` | 3.3 | core | S: one part copy per event | additive | another concept | P4, only if request fields prove error-prone |
| 15 | Persistent collections (`Index`/`KeyedSeq` style) for 100k-plus lists | 8 | library | M | additive | — | no for now |
