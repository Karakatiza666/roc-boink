# Roc Shpadoinkle with Signals: Technical Design

Status: design draft, revision 2, 2026-10-12. Plan steps 1 to 5 are done: the selection and quiet-write work (section 11.4), then step 5 (11.5): the debug check of the conventions, hydration, and an experimental direct-style task API with JSPI. Roc nightly `2026-10-11-7d256b9`, Zig 0.17.0, Joy `0.34.0` (fork), joy-html `0.17.0`.

Revision 2 replaces the Stage 2 and Stage 3 plan (vdom with lens slots) with block templates: the view is built one time, and updates go directly to the DOM nodes that changed, as in Solid and Svelte 5. Section 5 gives the reasons.

## 1. Goal

Implement the [Shpadoinkle](https://shpadoinkle.org/concepts) UI model in Roc for the browser:

| Shpadoinkle idea | Requirement |
|---|---|
| The view is a pure function of one model | No component state. No `Msg` type |
| A handler is a continuation | A state transformer `s -> s`, also for async replies |
| Components compose through lenses | `liftC` |
| Backends are polymorphic | One view value. Static HTML, the browser, and tests interpret it |

Add to this: updates as fine-grained as Solid and Svelte 5 (no view re-run, no tree diff), on our own platform with a Zig host.

## 2. Summary

| Decision | Choice |
|---|---|
| View | `view : Html(Model)`. A value, not a function. It is a template with holes that read the model |
| Hole | A function of the model, for example `text_of(\|m\| m.name)`. The host calls it again only when its scope is dirty |
| Handler | `on_click(\|s\| ...)` is `s -> s`. `on_click_with(\|s, ctx\| ...)` is `s, Ctx(s) => s` |
| Lens | `{ get : s -> a, over : s, (a -> a) -> s }`. Modify-shaped, so a write stays in place |
| Composition | `focus(lens, html)` and `each(lens, key, html)`. They lift holes and handlers one time, when the view is built |
| Reactivity | Write tracking by scope. A handler in item k of an `each` dirties only item k and its ancestors |
| Backends | `Html.render(view, model)` (static), the wasm host (live), and a pure test backend |
| Host | Zig. Templates are cloned from `<template>`. Hole values are cached. Keyed lists use the existing LIS code |
| Effects | Typed `Ctx(s)` methods on private hosted functions, one for each JS feature (section 7) |
| Subscriptions | Nodes in the view (`every`, `on_window`, `keyboard`, `on_port`, `on_url_change`). They start and stop with their block |
| Joy fork | Kept as is in `platform/`, as the regression baseline and the source of shared host code |

## 3. Background: Joy and the Zig host

```
app.roc (pure)  --roc build --target=wasm32-->  app.wasm = host.wasm + app
   init / update / render / subscriptions          | exports: start, dispatch*, cmd_ptr, effects_ptr, js_alloc
                                                   v
                                     runtime.js (mount)  <-->  DOM / fetch / timers
```

| Layer | Function | Location |
|---|---|---|
| App contract | `Model`, `Msg`, `init`, `update`, `render`, `subscriptions` | `platform/platform/main.roc:2-7` |
| Boxing | The host keeps the model and each handler as an opaque `Box` | `platform/platform/main.roc:93-115` |
| Render | Each update runs `render(model)`, builds a full tree, diffs it against the old tree | `platform/host/host.zig:1138` (`renderCurrent`) |
| Diff | Keyed children, LIS, one REORDER op | `platform/host/host.zig:895` (`diff`), `:965` (`diffChildren`) |
| Lazy | Skips a region when the thunk's function and capture bytes are equal | `platform/host/host.zig:590` (`lazySame`) |
| Effects | Closed union `Effect(msg)`, written to a buffer for `runtime.js` | `platform/platform/Effect.roc`, `platform/host/host.zig:1286` (`runCmds`) |

## 4. Stage 1: Shpadoinkle as a library on Joy (verified)

The message type is a continuation. This needs no platform change. The package is `package/`, the test app is `apps/calculator/`.

| Shpadoinkle | Roc | Location |
|---|---|---|
| `Continuation m a` | `Cont(a) := [Pure(a -> a), Io(a -> (a, List(Effect(Cont(a)))))]` | `package/Cont.roc:7` |
| `liftC` on a continuation | `Cont.lift` (also maps effect replies) | `package/Cont.roc:38` |
| `liftC` on Html | `Cont.lift_html = Html.map` plus `Cont.lift` | `package/Cont.roc:52` |
| Runtime | `update = \|model, msg\| msg.run(model)` | `apps/calculator/app.roc:51`, `package/Cont.roc:29` |

Verified: `apps/calculator/check.mjs` (5 checks, run by `zig build test`), including a reply that arrives after a later state change.

## 5. Analysis: why revision 1 is replaced

Revision 1 kept Joy's model: re-run the view, diff the trees, and skip clean lens slots. With the Zig host and new measurements, these problems are clear:

| Problem in revision 1 | Cause | Fix in revision 2 |
|---|---|---|
| Each update allocates a full tree and diffs it | The view is a function `Model -> Html` | The view is a value. Holes re-run, the tree does not |
| `liftC` walks the subtree on each render | `Html.map` at each lift level (joy-html `Html.roc:38`) | Lift happens one time, when the view is built |
| `Html.map` stops `lazy` from skipping | The mapped thunk is new on each render (joy-html `Html.roc:47`) | No `lazy`. A clean scope is not visited |
| Lazy skip compares closure capture bytes | No other way to see "same input" | Removed. Template identity is the node address, which is stable because the view lives for the whole run |
| Lens `liftC set get` copies the model on each write | `get` keeps a second reference, so `set` cannot write in place | Lenses carry `over`. Measured in 5.1 |
| Slot keys are strings the user writes for each `focus` | Two slots on the same data must have the same key | Disjoint scopes come from the structure. Only an optional keyed `focus` needs a key |
| `subscriptions : Model -> List(Sub)` is diffed after each update | A second view, outside the tree | Subscriptions are view nodes, with the lifetime of their block |
| Backends are not polymorphic | The host is the only interpreter of a dynamic tree | One `Html(s)` value, three interpreters (section 6.5) |

### 5.1 Lens shape and unique ownership

Roc writes in place when the reference count is 1. 20,000 writes to a 100,000-element list, `--opt=speed`, Roc nightly 2026-10-11:

| Case | File | Time |
|---|---|---|
| Unbox, update, rebox | `experiments/signals-sim/bench/unique.roc` | 0.00 s |
| Old model kept alive | `experiments/signals-sim/bench/shared.roc` | 1.91 s |
| Boxed continuation, called indirectly | `experiments/signals-sim/bench/cont.roc` | 0.00 s |
| Handler captures the rendered model | `experiments/signals-sim/bench/capture.roc` | 1.87 s |
| Get/set lens: `set(h(get(m)), m)` | `experiments/signals-sim/bench/lens_getset.roc` | 1.79 s |
| Modify lens: `over(m, h)` | `experiments/signals-sim/bench/lens_over.roc` | 0.00 s |
| Three modify lenses composed (field, list index, field) | `experiments/signals-sim/bench/lens_nested.roc` | 0.00 s |

Result: a lens must carry `over`. `get` is for reads only. `List.update` gives the index lens for `each`.

## 6. Design: block templates

### 6.1 Idea

`Html(s)` is a description with holes. Its meaning is still a function of the state:

```
render : Html(s), s -> Str          meaning of a view: one model in, one page out
```

So the core Shpadoinkle law holds, and becomes the main test oracle:

| Law | Check |
|---|---|
| After any event sequence, the live DOM equals `render(view, model)` built from nothing | `experiments/blocks-sim/main.roc:397` (expect), and in the host harness after each dispatch |

A template is static structure plus holes. The host builds the static part one time and keeps one cell for each hole:

```
view value (Roc, built once)          host (Zig)                          DOM
El "li"                               block: template #3, env [5]
  ClassOf  |t| ...   ---- hole 0 ---> cell: "open"        --SET_ATTR-->   <li class="open">
  OnClick  |t| ...   ---- handler --> id 41 -> (block, fn)  <--click--
  TextOf   |t| ...   ---- hole 1 ---> cell: "todo 5"      --SET_TEXT-->     todo 5
```

### 6.2 Types

Every hole and handler has one shape: it takes the root model, the env, and a depth. The env is the index path of the `each` items around the hole.

```roc
Env : List(U64)
Out(s) := [Txt(Str), Keys(List(Str)), New(s)]
Fn(s) : Box((s, Env, U64 -> Out(s)))
Attr(s) := [ClassOf(Fn(s)), OnClick(Fn(s))]
Html(s) := [Text(Str), TextOf(Fn(s)), El(Str, List(Attr(s)), List(Html(s))), Each(Fn(s), Html(s))]
```

Location: `experiments/blocks-sim/main.roc:6-24`. The real `Attr` adds the joy-html attributes (`attr_of`, `prop_of`, `bool_of`, `style_of`, the event kinds). The real `Html` adds `Switch` and subscription nodes (6.4).

| Choice | Reason |
|---|---|
| One callable shape `Fn(s)` | The host calls one kind of function. The ABI has one call path |
| Root model, not the part | Lifting composes `get` at build time. The host never sees lenses or part types |
| `Env` index path, not keys | `List.get` and `List.update` are O(1). The host updates the env when items move |
| `Attr` declared before `Html` | Nightly 2026-10-11 crashes in `roc check` when a nominal type refers to a later one that holds a boxed function (section 10) |

### 6.3 Lifting

`liftC` is a build-time function over the template. A zoom is a lens plus how many env entries it uses (`step`: 0 for `focus`, 1 for `each`).

| Part | Lifted form | Location |
|---|---|---|
| Read hole `f : Fn(a)` | `\|s, env, d\| f(get(s, env, d), env, d + step)` | `experiments/blocks-sim/main.roc:53` |
| Handler `k : Fn(a)` | `\|s, env, d\| New(over(s, env, d, \|a\| k(a, env, d + step)))` | `experiments/blocks-sim/main.roc:64` |
| Tree | Map over nodes, one time | `experiments/blocks-sim/main.roc:90` |
| `focus` | Zoom with the lens, step 0 | `experiments/blocks-sim/main.roc:116` |
| `each` | Zoom with `List.get` / `List.update` at `env[d]`, step 1 | `experiments/blocks-sim/main.roc:126` |

### 6.4 Combinators

| Combinator | Type | Shpadoinkle |
|---|---|---|
| `text`, `el`, `class`, `attr` | static | `text`, `h` |
| `text_of`, `class_of`, `attr_of`, `prop_of`, `bool_of` | `(s -> X) -> ...` | a view that reads the model |
| `on_click`, `on_input`, `on_key` | `(s -> s)`, `(Str, s -> s)`, ... | `onClick` |
| `on_click_with` | `(s, Ctx(s) => s)` | `onClickM` |
| `focus` | `Lens(s, a), Html(a) -> Html(s)` | `liftC` |
| `each` | `Lens(s, List(a)), (a -> Str), Html(a) -> Html(s)` | keyed list |
| `each_sel` | `Lens(s, List(a)), (a -> Str), Lens(s, Str), Html(Html.Sel(a)) -> Html(s)` | keyed list with a selection (Solid `createSelector`). The item reads `Html.Sel(a)`: `item()`, `selected()`, `map(f)`, `Html.Sel.lens({})` |
| `on_select(event)`, `on_click_select({})` | `Attr(Html.Sel(a))` | in an `each_sel` item: make this item the selected one |
| `on_at(lens, event, f)`, `on_input_at`, `on_click_at` | `Lens(s, a), Str, (Str, a -> a) -> Attr(s)` | a quiet handler: it writes only the part behind `lens`, which holds no `each` list (6.6) |
| `show` | `(s -> Bool), Html(s) -> Html(s)` | conditional |
| `switch` | `(s -> Str), (Str -> Html(s)) -> Html(s)` | `eitherH`, routes. The host caches one template for each key |
| `focus_try` | `Lens(s, Try(a, e)), Html(a) -> Html(s)` | `liftMC` |
| `every`, `on_window` | `U64, (I64, s -> s) -> Html(s)`, `Str, (Str, s -> s) -> Html(s)` | subscriptions (all of them in 7.2) |

Example, shortened from `experiments/blocks-sim/main.roc:332-349`:

```roc
todo_item : Html(Todo)
todo_item = el("li", [class_of(|t| if t.done "done" else "open"), on_click(|t| { ..t, done: !t.done })], [text_of(|t| t.title)])

view : Html(Model)
view = el("div", [], [
	el("ul", [], [each(todos_lens, |t| t.id, todo_item)]),
	text_of(|m| "${m.todos.keep_if(|t| !t.done).len().to_str()} left"),
])
```

### 6.5 Backends

| Backend | Interpretation of `Html(s)` | Status |
|---|---|---|
| Static | `render(view, model) : Str`. Call every hole one time. Escapes text and attribute values | Done: `Html.render` (`package/Html.roc:223`) |
| Live (wasm host) | Mount: clone templates, fill cells. Event: run the handler, refresh dirty scopes | Done (step 2): `shpadoinkle/host/host.zig`, section 8 |
| Test | Pure. Mount to a tree, fire handlers by position or selector, compare with `render`, count hole calls and DOM writes | Done: `TestHost` (`package/TestHost.roc:51`) |
| Hydration | Static HTML from the server (`Html.render`), then the live host adopts the nodes by template path | Done (step 5): `hydrateFrom`, `adoptBlock` (`shpadoinkle/www/runtime.js:325`, `:351`), 11.7 |

### 6.6 Update rule

A handler runs in a block. Its env is the write origin. After the write:

| Scope | Refresh? | Reason |
|---|---|---|
| Ancestors of the origin (up to the root) | Yes | They can read the whole part that changed |
| The origin and its descendants | Yes | They read the changed part |
| Other items of the same `each` | No | An item reads only its own item. The write went to a different index. The types make this true |
| Sibling `focus` scopes with a different key | No | Only for `focus_keyed(key, lens, html)`. The user states the lenses are disjoint |
| Sibling unkeyed `focus` scopes | Yes | Two lenses can overlap. No key, no skip |
| Items of an `each`, after a quiet write | Only the item on the origin path. No keys call, no reconcile | A quiet handler (`on_at`, `on_select`) writes no list an `each` shows (6.7) |
| Items of an `each_sel` whose key is the old or the new selected key | Yes, fully | Their `selected()` changed. The host calls the selected key hole one time for each refresh of the slot |

Refresh of a hole: call it, compare with the cell, write the DOM only when the value changed. Refresh of an `each`: call the keys hole, reconcile by key with LIS, mount new items, remove old items, then refresh the items the rule selects. After a quiet write, an `each` is not reconciled: only the hot item and the selection items refresh.

A handler has a mode (`Attr.On(event, mode, f)`, `package/Attr.roc:16`): bit 1 "up" (the origin is the scope of the list around the item: `on_list`, `on_select`), bit 2 "quiet". The handlers of one element for one event are quiet only when all of them are quiet with the same origin (`shpadoinkle/host/compile.zig:301`, `package/TestHost.roc:623`).

| Write | Origin | Quiet | Holes on TodoMVC (100 todos) or jsbench (1,000 rows) |
|---|---|---|---|
| Root handler (`on_input`, `on_click`) | root | no | 412 |
| `on_input_at(draft_lens, ...)` in new-todo | root | yes | 11 |
| Item handler | item | no | 16 |
| `on_click_list` (step 4 "select row") | list scope | no | 3,001 |
| `on_click_select` in an `each_sel` item | list scope | yes | 7 (selected key hole, 3 holes in the old row, 3 in the new) |

Simulation result: 100 todos, `experiments/blocks-sim/main.roc` (`tools/roc/roc experiments/blocks-sim/main.roc`):

| Event | Holes called | DOM writes | Live equals `render` |
|---|---|---|---|
| Mount | 202 | 303 | yes |
| Toggle item 5 | 4 | 2 | yes |
| Root click (adds an item) | 204 | 4 | yes |

`roc test experiments/blocks-sim/main.roc` passes (2 expects). Break checks:

| Break | Result |
|---|---|
| Refresh every item (`hot = Err(NoItem)`) | The cost expect fails |
| Keep the old value in a refreshed cell | The render-law expect fails |

The root click calls every hole: a root handler has no lens, so all scopes are dirty. This costs one closure call and one string compare per hole, with no tree allocation. Write root fields with a quiet handler (`on_input_at`) or put them behind `focus_keyed` when it matters (11.4).

### 6.7 Rules

| Rule | Reason | Enforcement |
|---|---|---|
| Handlers and holes do not capture the model | A capture keeps the old model, so each write copies (5.1) | The model comes as an argument. Not checked: `copies_test` measures copies on its own app only |
| Lenses use `over` | `get` then `set` copies (5.1) | The `Lens` type has no `set` |
| `focus_keyed` keys show real disjointness | A wrong key skips a changed scope | Convention. The debug check (11.6) calls the holes of a skipped scope again and reports a change |
| Keys of an `each` are unique among siblings | Reconcile matches by key | The debug check reports the first duplicate key (`dbgKeys`, `shpadoinkle/host/host.zig:1234`) |
| The lens of a quiet handler (`on_at`) is not, does not hold, and is not in a list that an `each` shows, other than the items around the handler | A quiet refresh does not reconcile and skips the other items | Convention. The debug check compares each scope with a fresh call after a quiet refresh (11.6) |
| The selection lens of `each_sel` writes only the selection | `on_select` is quiet | Convention. The debug check reports a list write, as for `on_at` |
| An item of an `each_sel` cannot change the selection | The host refreshes items by the selected key, not by item writes | Types: `Html.Sel` is opaque, only `each_sel` makes one (`package/Html.roc:37`). A forged `Html.Sel` and `on_click_select` in an `Html(a)` are type errors |

### 6.8 Package (plan step 1)

`tools/roc/roc test package/main.roc` passes 109 expects (34 of them are in `package/`, the others come from the platform and joy-html).

| Module | Content | Location |
|---|---|---|
| `Out` | Step 4: one plain function type for each kind, no `Box`: `Out.Text`, `Out.Flag`, `Out.Keys`, `Out.Fn`, `Out.Reply`, `Out.Pred` | `package/Out.roc:11`-`:27` |
| `Lens` | `Lens(s, a) := { get, over }`, no `set`. `new`, `read`, `modify`, `compose` | `package/Lens.roc:3` |
| `Ctx` | `Ctx(s)`: one primitive field for each hosted function, the typed effect methods (7.1), `Ctx.Act(s)`, `none`, `zoom` | `package/Ctx.roc:8` |
| `Attr` | `Static`, `AttrOf`, `PropOf`, `BoolOf`, `StyleOf`, `On` (with a mode, 6.6), `OnWith`, `RemoveIf`, `OnList`, `Select` | `package/Attr.roc:6` |
| `Html` | Nodes, combinators of 6.4, `Html.Sel` (`:37`), lifting, static backend | `package/Html.roc:8`, lifting `:322`-`:497` |
| `TestHost` | Test backend: mount, refresh (6.6) with keyed reconcile and LIS move count, quiet writes and the selection, selectors | `package/TestHost.roc:58`, refresh `:249`, quiet `:287`, reconcile `:360` |
| `TodoMvc` | TodoMVC on the package, with render-law and cost expects | `package/TodoMvc.roc:22`, expects `:240`-`:338` |
| `CtxTyping` | Compile check: `Ctx` replies through `each` and `focus` | `package/CtxTyping.roc:12` |

Types after step 4 (all holes and handlers are already lifted to the root model). Arguments: model, env, depth (0 at the root), and event data for a handler. Step 1 had one boxed shape `Fn(s) : Box((s, List(U64), U64, Str -> Out(s)))` with `Out(s) := [Txt(Str), Keys(List(Str)), Flag(Bool), New(s)]`. Step 4 removed the `Box` and the tag union (11.3):

```roc
Out.Text(s) : (s, List(U64), U64 -> Str)          # text, attribute, property, style hole; switch key
Out.Flag(s) : (s, List(U64), U64 -> Bool)         # bool_of, show
Out.Keys(s) : (s, List(U64), U64 -> List(Str))    # each
Out.Fn(s) : (s, List(U64), U64, Str -> s)         # handler
Out.Reply(s) : (s, List(U64), U64 -> s)           # effect reply
Out.Pred(s) : (s, List(U64), U64, Str -> Bool)    # remove_if
Ctx.Act(s) : (s, List(U64), U64, Str, Ctx(s) => s)
Attr(s) := [Static(Str, Str), AttrOf(Str, Out.Text(s)), PropOf(..), BoolOf(Str, Out.Flag(s)), StyleOf(..),
	On(Str, U8, Out.Fn(s)), OnWith(Str, Ctx.Act(s)), RemoveIf(Str, Out.Pred(s)),
	OnList(Str, (Str, U64, List(s) -> List(s))), Select(Str)]
Html(s) := [Text(Str), TextOf(Out.Text(s)), El(Str, List(Attr(s)), List(Html(s))), Each(Out.Keys(s), Html(s)),
	EachSel(Out.Keys(s), Out.Text(s), Html(s)),
	Show(Out.Flag(s), Html(s)), Switch(Out.Text(s), (Str -> Html(s))), Keyed(Str, Html(s)), Sub(Str, Str, Attr(s))]
Html.Sel(a) :: { item : a, sel : Str, key : a -> Str }      # opaque, made only by each_sel
```

Changes from 6.2 to 6.4:

| Change | Reason |
|---|---|
| `Fn(s)` has a fourth argument, the event data (`Str`) | `on_input` and `on_key` need the value and the key. One call shape stays |
| `Out` has `Flag(Bool)` | `bool_of`, `show` and `focus_try` read a `Bool` |
| `RemoveIf(event, p)` and `remove_if`, `on_click_remove` | An item handler can change only its own item, so it cannot delete itself. `each` lifts `RemoveIf` to a list write (`package/Html.roc:342`). Outside an `each` it does nothing |
| `Ctx(s)` is a record of primitives, one for each hosted function (step 3, 7.1) | The reply type is fixed by each method. `Ctx.zoom` lifts replies with the same zoom as handlers. The package cannot import the platform, so the platform fills the record (`ctx_for`) |
| A handler with a `Ctx` takes the part out with the zoom's `take!` and puts it back with `put` (step 4, `lift_act_with`, `package/Html.roc:319`) | An effectful function cannot run inside `over`. In an `each`, `take!` swaps the item to the end of the list and drops it, so the item is unique during the handler (`package/Html.roc:133`). Step 3 read the part and wrote it with `over`, so the part was shared and a write in it copied (5.1, 11.3) |
| `on_list` and `on_click_list` (step 4): a handler in an item that writes the whole list, with the item index (`package/Html.roc:131`). `each` makes it an `On` with mode "up" | A write of other items. The host refreshes the scope of the list, so all items refresh (8.2). For a selection, `each_sel` replaced it (11.4). Not in an `each_sel` item (a crash at build) |
| `each_sel`, `Html.Sel`, `on_select` (11.4) | Selection with O(1) holes, with the selected key in the model |
| `on`/`OnUp` merged into `On(event, mode, f)`; `on_at` gives mode quiet (11.4) | Each `Attr` variant costs about 2.5 KB of app wasm (one match arm in each lift instance) |
| The zoom has `drop` (for `remove_if`) and `select` (for `on_select`), `package/Html.roc:332` | `each_sel` items are `Html.Sel` values, so a list-shaped `remove_if` would wrap the whole list |
| `switch` lifts a branch when the host asks for it | The branch is a function. The test host keeps one template for each key |
| `class` and `class_of` are both `class` attributes | Use one `class_of` when the class has a static part |

Cost on TodoMVC with 100 todos (test backend):

| Event | Holes called | DOM writes | Reason |
|---|---|---|---|
| Mount | 412 | 830 | |
| Toggle one item | 16 | 5 | 4 item holes plus 12 root holes. Same for 10 and 100 todos |
| Type in an item's edit field | 17 | 1 | 5 item holes plus 12 root holes |
| Delete one item | 12 | 2 | 1 remove, 1 count. No moves |
| Type in the new-todo field | 11 | 1 | `on_input_at`: quiet, no keys call, no item (11.4). Before: 412 |
| Click the current filter | 11 | 0 | `on_click_at`. Before: 412 |
| Add one item | 416 | 10 | Root handler. Only the new item is written |
| Change the filter | 508 | 795 | `switch` mounts the branch of the new key again |
| Toggle all | 412 | 204 | Root handler |

Break checks (each one is reverted after the run):

| Break | Expects that fail |
|---|---|
| A refreshed hole keeps its old value (`TestHost.roc:245`) | 9: render law in TodoMVC and in `TestHost` |
| Refresh every item, not only the hot item (`TestHost.roc:268`) | 3: toggle cost, edit cost, nested-each cost |
| No write for moved items (`TestHost.roc:300`) | 1: reverse reconcile |
| No `focus_keyed` skip (`TestHost.roc:340`) | 1: `focus_keyed` cost |
| `remove_if` removes the next index (`Html.roc:342`) | 4: nested each, TodoMVC delete and edit |
| No `"` escape in attribute values (`Html.roc:472`) | 1: escape expect |
| `show` never hides (`TestHost.roc:316`) | 3: TodoMVC filters, edit, scenario |
| `switch` never changes the branch (`TestHost.roc:322`) | 2: TodoMVC filters and scenario |
| No selection fan-out in `TestHost` (`fan` always `[]`) | 1: `each_sel` select cost (old row keeps its class) |
| Quiet ignored in `TestHost` (`refresh_all`) | 5: `on_input_at` cost, `each_sel` select cost, quiet item, TodoMVC typing and filter cost |
| Quiet refresh skips the hot item (`TestHost.roc:287`) | 1: `on_input_at` in an item |
| Quiet when any handler is quiet (`TestHost.roc:623`) | 2: mixed handlers, `each_sel` item writes |
| `on_click_select` in an `Html(a)` (plain `each`) | Type mismatch: `Html(Html.Sel(a))` is not `Html(Str)` |
| A forged `Html.Sel` record | Type mismatch: a record is not `Html.Sel(Str)` |
| An item reply that writes the root model (`CtxTyping.roc:26`) | Type mismatch: `Html({ body, id, items })` is not `Html({ body, id })` |
| A reply that uses the body as a number | Type error: `Str` has no `plus` |
| A `focus` reply that writes a wrong field type (`CtxTyping.roc:42`) | Type mismatch: `title : I64` is not `title : Str` |

## 7. Effects

Done in plan step 3. From Stage 2 (`experiments/platform-sketch/`), with one change: the handler gets the state.

| Topic | Design |
|---|---|
| Handler | `on_click_with(\|s, ctx\| ...)` has type `s, Ctx(s) => s`. It reads the state, starts effects, returns the new state |
| Reply | Each `Ctx` method takes a reply `X -> (s -> s)` with a fixed `X`. The host applies it to the state at reply time |
| Type safety | Hosted functions take `Box((X -> Out.Fn(a)))` with a free `a`. They are in `shpadoinkle/platform/Host.roc`, which the platform does not expose, so only `Ctx(s)` calls them. A reply of the wrong type is a type error (checks below) |
| Reply target | The reply carries the block handle. The host finds the current env at reply time, so a moved item still gets its reply |
| Removed block | The reply is dropped (`stat_dropped`). Shpadoinkle applies it anyway, but here the target does not exist |
| New JS feature | One hosted function in Zig, one `Ctx` primitive and method. A new payload type also needs one `roc_reply_*` entry point |

```
handler: ctx.get!(url, reply)                                  package/Ctx.roc:47
  -> (ctx.send_http!)("GET", url, [], [], 0, |raw| to_fn(reply(http_try(raw))))
  -> ctx_for(block): Host.http!(block, ..., Box.box(reply))      shpadoinkle/platform/main.roc:93
  -> roc_http: keep (block, reply, kind http) as id, queue entry  shpadoinkle/host/host.zig:726
runtime.js runEffects: fetch(...)                                shpadoinkle/www/runtime.js:384
  -> reply_http(id, status, headers, body)                       shpadoinkle/host/host.zig:867
  -> takeReply: block live? env and origin of the block          :842
  -> roc_reply_http(model, reply, status, headers, body, env)    shpadoinkle/platform/main.roc:157
  -> refresh from the root (6.6)
```

### 7.1 Effect methods

One hosted function for each JS feature (`shpadoinkle/platform/Host.roc:8`). The `Ctx` methods are in `package/Ctx.roc:41`-`:112`.

| `Ctx` method | Reply | Hosted function | Joy equivalent |
|---|---|---|---|
| `request!(req)`, `get!(url)`, `post!(url, body)` | `Try(Response, [HttpErr([Timeout, NetworkError])])` | `http!` (method, url, headers, body, timeout) | `Http.request`, `get`, `post` |
| `post_file!(url, file, headers)` | same | `http_file!` | `Http.post_file` |
| `after!(ms)`, `now!` | `s -> s`, `I64` | `timer!` (key "") | `Time.after` |
| `debounce!(key, ms)`, `cancel!(key)` | `s -> s` | `timer!` (with a key), `cancel!` | `Time.debounce`, `Time.cancel` |
| `digest!(alg, bytes)`, `digest_file!(alg, file)` | `List(U8)` (empty on failure) | `digest!`, `digest_file!` | `WebCrypto.digest`, `digest_file` |
| `current_url!` | `Str` | `url!` | flags in `init` |
| `log!`, `navigate!`, `push_url!`, `replace_url!` | none | `log!`, `navigate!`, `push_url!`, `replace_url!` | `Console.log`, `DOM.*` |
| `port_send!(name, value)` | none | `port!` | `Port.send` |
| `show_modal!`, `close_modal!` | none | `show_modal!`, `close_modal!` | `DOM.show_modal`, `close_modal` |

Joy has no random, local storage or focus effect, so the block platform has none yet. Joy's file range (`request_file`) and the HTTP timeout of a file upload are not ported.

| Choice | Reason |
|---|---|
| `Ctx(s)` is a record of primitives (`send_http!`, ...), one for each hosted function. The platform builds it in `ctx_for(block)` | The package cannot import a platform module. The record is the only way for package methods to reach hosted functions |
| One `roc_reply_*` entry point for each payload type: `http`, `time`, `bytes`, `str` (`main.roc:157`-`:166`) | The host does not build Roc values of the payload types. Glue gives the layouts. The host checks that the reply kind matches the entry point (`takeReply`) |
| HTTP headers cross as `"name\tvalue"` lines, Roc splits them (`header_list`, `main.roc:175`) | The host builds no Roc records |
| Effect queue fields are inline (length, words), not host copies | JS reads them before the next call. `effects_clear` frees nothing |
| `debounce!` is a keyed timer in JS, as in Joy. A new timer with the same key drops the old reply (`drop_reply`) | The old reply holds a closure. It must go back to the host to be freed |
| `modal`: the view also sets `open` with `bool_of` | `showModal` adds `open`. Without it in the model, the render law fails on the next update. `runtime.js` opens the dialog again as a modal when the view set `open` first |

Type checks (temporary files, removed after the run):

| Bad code | Result |
|---|---|
| `ctx.now!(\|t\| \|m\| { ..m, typed: t })` with `typed : Str` | Type mismatch: `Html({ typed: I64 })` |
| `ctx.get!(url, \|body\| \|m\| { ..m, typed: body })` | Type mismatch: `Html({ typed: Try({ body: List(U8), headers: ..., status: U16 }, [HttpErr(...)]) })` |
| `ctx.digest!(Sha256, [1], \|h\| \|m\| { ..m, typed: h })` | Type mismatch: `Html({ typed: List(U8) })` |
| `import pf.Host` in an app | "package module is private" |
| In `ctx_for`: `send_url!` calls `Host.timer!` (an `I64` reply for a `Str` reply) | Type mismatch in `shpadoinkle/platform/main.roc` |

### 7.2 Subscriptions

A subscription is a view node `Sub(kind, arg, handler)`. The handler is an `On` or `OnWith` attribute, so it can use a `Ctx` and lifts like a handler (`package/Html.roc:380`). `Template.roc` lowers it to a subscription op with a boxed act (`shpadoinkle/platform/Template.roc:63`), and `compile.zig` puts it in `subs`. It is not a DOM node.

| Combinator | Source in `runtime.js` (`startSub`, `:231`) | Event data |
|---|---|---|
| `every(ms, \|t, s\| ...)` | `setInterval` | the time |
| `on_window(event, \|data, s\| ...)` | `window` listener | the key name of a key event, else "" |
| `keyboard(event, keys, prevent, \|e, s\| ...)`, `on_key_down` | `document` listener, key filter and `preventDefault` in JS | `KeyEvent` (`package/Html.roc:176`) |
| `on_port(name, ...)`, `on_port_with` | `app.sendPort(name, value)` | the value |
| `on_url_change(\|url, s\| ...)` | `popstate` | the current URL |

| Lifetime | Location |
|---|---|
| `mountBlock` writes a `SUB` op for each sub of the template | `shpadoinkle/host/host.zig:453` |
| `freeBlock`, the one place where a block dies, writes `UNSUB`. That covers `show` hide, `switch` change, item removal and nested blocks | `:236` |
| A source fires `fire(block, index, data)`. The host runs the sub `Act` like a handler, with the `Ctx` and env of its block | `:692`, `runAct` `:696` |
| A late fire for a freed block is dropped (handle generation) | `liveBlock` `:926` |

`Html.on_file` and `on_file_with` (`package/Html.roc:214`) are attributes, not subscriptions: the change event of a file input gives `FileInfo` (`id`, `name`, `size`, `mime`). JS keeps the `File`. `post_file!` and `digest_file!` use the id.

## 8. Platform and host

Done in plan step 2. The platform is `shpadoinkle/`. Its layout is the same as `platform/` (Joy).

### 8.1 Contract

```roc
platform ""
	requires { [Model : model] for init! : Str, Ctx(Model) => Model, view : Html(Model) }
```

Location: `shpadoinkle/platform/main.roc:1-2`. The app and the platform get `Html`, `Ctx` and the other package types from `package/core.roc`, a package header without `Cont`, so it has no Joy dependency (`package/main.roc` depends on the Joy platform, and a platform cannot use that package).

| Joy | Block platform |
|---|---|
| `Model`, `Msg`, `init`, `update`, `render`, `subscriptions` | `Model`, `init!`, `view` |
| `render` runs on each update | `view` is read one time, at start |

Entry points the host calls (`shpadoinkle/platform/main.roc`). The model is an opaque `Box(Model)`, as in Joy. Each function consumes its arguments, so the host adds a reference to what it keeps. Since step 4, holes, handlers, branches and replies are not entry points: they are boxed functions that the host calls directly (8.2, 11.3).

| Symbol | Roc type | Location |
|---|---|---|
| `roc_init` | `Str => Box(Model)`. Calls `init!` with the `Ctx` of the root block (handle 0) | `:66` |
| `roc_view` | `{} -> Template(Model)`. The lowered view: a flat list of ops (8.2) | `:99` |
| `roc_render` | `Box(Model) -> Str`. `Html.render` for the render law check, through the `law` package. "" in a release build | `:103` |
| `roc_drop_str`, `roc_drop_keys`, `roc_drop_model` | Droppers. A dropped reply is freed by the host (`abi.decrefErasedCallable`) | `:127`-`:134` |
| `roc_drop_hole` | Not called. Its type makes the glue emit `Template.Call` | `:138` |
| `roc_http`, `roc_timer`, ... (hosted, 14) | One for each JS feature (7.1). `Ctx` calls them through `ctx_for` (`:71`). A reply is a `Box(({ model, env, <payload> } -> Box(Model)))` that the host calls | `shpadoinkle/platform/Host.roc:8` |
| `roc_task`, `roc_await_http` (hosted, experimental) | `U32, Box((U32 => Box(({ model, env } -> Box(Model))))) => {}` and `Str, Str, List(U8) => { status, body }`. A direct-style task and its wait (11.8) | `shpadoinkle/platform/Host.roc:48`, `:51` |

The boxed functions in the ops take one record, `Template.Call(s) : { model : Box(s), env : List(U64), ev : Str, block : U32 }` (`shpadoinkle/platform/Template.roc:17`), and consume it:

| Function | Type | Host call |
|---|---|---|
| Hole, `show` flag, `switch` key | `Box((Call(s) -> Str))`. A flag gives "" for false | `callText`, `callFlag` (`shpadoinkle/host/host.zig:316`, `:325`) |
| `each` keys | `Box((Call(s) -> List(Str)))` | `callKeys` (`:332`) |
| Handler, subscription | `Box((Call(s) => Box(s)))`. Only a `With` handler builds the `Ctx` of its block (`group`, `Template.roc:105`) | `runAct` (`:696`) |
| `switch` branch | `Box((Str -> Template(s)))` | `branchTemplate` (`:142`) |

After a change to these types, regenerate the glue: `ulimit -s unlimited; tools/roc/roc glue <roc-src>/src/glue/src/ZigGlue.roc shpadoinkle/host shpadoinkle/platform/main.roc`. The host derives the op layout from the entry point types (`shpadoinkle/host/host.zig:31-71`), so a change fails at compile time. The argument records are glue names with a hash (`__AnonStruct_...`, `:36`-`:45`); check them after a regeneration. Step 5 added two hosted functions; the regeneration kept all old names and added `__AnonStruct_64f74e7884c6c089` (task reply argument) and `__AnonStruct_b2089083ec4d1f54` (response of a wait).

### 8.2 Template lowering (Roc) and compiler (Zig)

The host does not walk Roc tag unions. Step 4 split the template compiler in two (11.3). `Template.lower` (`shpadoinkle/platform/Template.roc:32`) walks the view one time and gives a flat list of ops in pre-order, `Template.Op` (`:28`): `{ code, n, a, b, text, keys, act, branch }`. Fields an op does not use hold a shared stub.

| Code | Op | Fields |
|---|---|---|
| 1 | Element | `a` tag, `n` children. Its attribute ops follow, then its children |
| 2, 3 | Static text, text hole | `a`; `text` |
| 4, 5, 7 | `each`, `show`, `focus_keyed`. One child node follows | `keys`; `text` (flag); `a` key |
| 9 | `each_sel`. One child node follows | `keys`, `text` (selected key) |
| 6 | `switch` | `text` (key), `branch` |
| 8 | Subscription | `a` kind, `b` argument, `act` |
| 10-14 | Static attribute, attribute, property, boolean, style hole | `a` name, `b` value; `text` |
| 20 to 23 | Handler; the mode is the code minus 20 (6.6): 21 `on_list`, 22 `on_at`, 23 `on_select` | `a` event, `act` |

`shpadoinkle/host/compile.zig` (`Compiler.compile`, `:102`) reads the ops and builds the templates in host memory:

| Field | Content |
|---|---|
| `html` | HTML of the fragment. Static attributes and text are in it, escaped as in `Html.render` (`escape`, `:312`) |
| `refs` | Node paths (child indexes from the top of the fragment) of the nodes the host addresses. One ref for each node (`refOf`, `:149`) |
| `holes` | `{ kind, ref, name, f }`. Kind 0 text, 1 attribute, 2 property, 3 boolean attribute, 4 style property |
| `handlers` | `{ ref, event, off, len, mode }`. All handlers of one element for one event, run in order (`acts[off..off+len]`). `mode`: `MODE_UP` when one of them is "up", `MODE_QUIET` when all are quiet with one origin (`compile.zig:301`) |
| `slots` | `{ kind, ref, text, keys, child, key, branch }` at an anchor comment. Kind 0 `each`, 1 `show`, 2 `switch`, 3 `focus_keyed`, 4 `each_sel` (`text` is the selected key hole). `child` is the index of the child template |
| `subs` | `{ kind, arg, act }` for each subscription node (7.2) |
| `first`, `last`, `lead` | Refs of the first and last top-level nodes, and the slot whose anchor is the first top-level node. They give the DOM range of a block |

| Choice | Reason |
|---|---|
| A text hole is a comment `<!---->` in the template. The first write puts a text node in its place | Adjacent text in the HTML string would parse as one text node |
| Adjacent static texts count as one node. A template without nodes gets one comment | The paths must match what the HTML parser builds. A block always has a DOM range |
| Style holes of an element go last, one for each property. The host joins them into one `style` attribute (`writeStyle`, `host.zig:374`) | The same string as the static backend, without a Roc join function |
| The handlers of one element for one event run in order, then one refresh (`runAct`, `host.zig:696`) | Same as `TestHost.apply`. TodoMVC needs it: Enter in the edit field runs `edit_key` and `remove_if` on the same model |
| A handler gives the new model. No fallback to the old model | A fallback keeps the model alive during the call, so the write copies (5.1, 6.7, 11.3) |
| Lowering in Roc, compiling in Zig | The Roc compile was the largest part of the base size (11.3). Roc only makes the boxes, the host does the string and path work |
| A `switch` branch is lowered when the host asks for its key | The branch is a function of the key |

`roc test shpadoinkle/platform/main.roc` passes 16 expects (5 in `Template.roc`, 2 in `main.roc`, the others in the package). `compile.zig` has 9 Zig tests (`:386`-`:495`), run by `zig build test`.

### 8.3 Host (Zig)

```
start                -> roc_view -> ops -> compile.zig -> templates -> mount root block
dispatch(block, handler, data), fire(block, sub, data), reply_*(id, payload)
  -> call the boxed act or reply ({ model, env, ev, block }) = model'   in place, model stays unique
  -> refresh from the root (6.6)                                       hole calls, cell compares
  -> ops                                                               CLONE, TEXT, ATTR, PROP, BOOL, ON, MOVE, REMOVE, SUB, UNSUB
runtime.js applies ops by node handle, then (check mode) compares the DOM with roc_render, then runs the effect queue
```

| Part | Location |
|---|---|
| Shared code: allocator, spans, `roc_*` callbacks, `js_alloc`, stack canary, word buffers, log queue, string interning, LIS | `hostlib/` (`alloc.zig`, `canary.zig`, `roc.zig`, `wordbuf.zig`, `intern.zig`, `lis.zig`, `mem.zig`). Both hosts import it. The Joy host uses `lib.lis.markStay` in `diffChildren` (`platform/host/host.zig:1090`) |
| Template compiler | `shpadoinkle/host/compile.zig` (8.2) |
| Template table, `switch` cache (one template for each key of a template slot) | `shpadoinkle/host/host.zig:106`, `:147` |
| Blocks: template, parent, item index (env entry), key, node handle base, cells, slot children (a slot key is the `switch` key or the selected key). Handle = index + 12-bit generation | `:178`, `:198` |
| Calls into Roc: `callErased` (the boxed function borrowed, the argument consumed) | `:281` |
| Mount | `mountBlock` `:434`, `mountSlot` `:484` |
| Refresh (rule 6.6): `on` = origin steps the scope path matches. Hot item of an `each`, keyed sibling skip | `refreshBlock` `:555`, `refreshSlot` `:566` |
| Keyed reconcile: plan (match by key, LIS), remove, mount, move, then refresh. Quiet: no keys call, only the hot item. Selection: `selChanged`, `inFan` | `reconcile` `:647` (quiet `:651`), `:625`, `:639`, `shpadoinkle/host/keyed.zig:43` |
| Handler: env, origin (the list scope for mode "up"), acts in order, `stat_write`, quiet refresh | `runAct` `:753` (mode `:763`), `listScope` `:1027`, `refreshAll` `:1036` |
| Effects: hosted functions write the effect queue and keep (block handle, reply, payload kind). `reply_*` drops a reply when the block is gone | `:796`-`:1145`, `takeReply` `:1058`, `applyReply` `:1129` |
| Subscriptions: `SUB` at mount, `UNSUB` in `freeBlock`, `fire` | `:460`, `:244`, `:749` |
| Debug check of the conventions (check host only, 11.6) | `:1189`-`:1395`: `dbgKeys` `:1234`, `verify` `:1276`, hooks under `if (DEBUG)` at `:491`, `:606`, `:666`, `:764`, `:1047` |
| Direct-style tasks (experimental, 11.8): `roc_task`, `roc_await_http`, `run_task`, `finish_task` | `:946`-`:1001` |
| Ops | `shpadoinkle/host/ops.zig` |
| Runtime: ops, delegated events, subscriptions, effects, render law check, broken promises, hydration, tasks | `shpadoinkle/www/runtime.js` (`run` `:165`, `hydrateFrom` `:325`, `startSub` `:414`, `readEffects` `:468`, `runEffects` `:569`, `runTask` `:651`, `onEvent` `:715`, `checkPromises` `:773`, `checkLaw` `:784`) |

| Ops and DOM | Choice | Reason |
|---|---|---|
| Node address | Integer handle into a JS array. A block of template T takes `refs` handles. Freed bases are reused per template | Pre-order indexes change when lists change |
| Block creation | `<template>` plus `cloneNode(true)`, then ref paths to handles | The fastest DOM creation (Solid, Svelte 5) |
| Block DOM range | From `first` (or the first child of the lead slot) to `last`. Children of a slot go before its anchor | MOVE and REMOVE of a block are one range op |
| Events | One listener for each event type on the root, capture phase. Nearest element first, then ancestors. Event data: key name, `"true"`/`"false"` for a checkbox, or the value | No listener churn when blocks mount. `blur` arrives too |
| Property hole | Sets the property and the attribute | The DOM stays equal to the static render |
| Cell values | Host-owned byte copies. Roc strings are dropped at once | No Roc lifetimes in the host |

Render law harness: with `check: true` (on in the example pages, off with `?nocheck`), `runtime.js` calls `render_static` after each update, parses it into a `<template>`, and compares a canonical form of both DOMs (comments dropped, adjacent texts joined, attributes sorted). The result is `app.law`. In check mode the runtime also reads the broken promises of the debug check (11.6) into `app.promises`. `Browser.law!` (`shpadoinkle/tests/e2e/Browser.roc:28`) and `TodoPage.close!` fail on a broken law or on any promise line, so each browser test of a correct app checks both.

### 8.4 Cost per update

| Event | Joy vdom (current) | Block host |
|---|---|---|
| Toggle one item of n | Build n-row tree, diff n rows | 1 handler, holes of that item plus ancestors |
| Text input in a form field | Full view and diff | Holes of the field scope plus ancestors |
| Add an item at the root | Full view and diff | O(n) key compare, O(holes) calls, one block clone |
| Allocation per update | The whole tree | Changed strings only |

Measured on TodoMVC with 100 todos (`shpadoinkle/examples/todomvc/`, `?n=100`, headless Chromium, `--opt=speed`). Time is `stats.ms`: host and DOM work, without the law check, in 0.1 ms steps. The hole counts are the same as the test backend (6.8). Rows after "Delete one item" have 99 or 100 todos. The render law held after each step.

| Event | Holes called | DOM ops | Time (ms) |
|---|---|---|---|
| Mount | 412 | 616 | 6.9 |
| Toggle one item | 16 | 5 | 0.9 |
| Start edit (double click) | 17 | 6 | 0.2 |
| Type in an item's edit field | 17 | 1 | 0.1 |
| Delete one item | 12 | 2 | 0.2 |
| Type in the new-todo field | 11 (408 before 11.4) | 1 | 0.2 (0.4) |
| Add one item | 412 | 8 | 0.4 |
| Change the filter | 508 | 698 | 2.8 |
| Toggle all | 412 | 200 | 0.5 |

Sizes (`--opt=speed`): block host `host.wasm` 33,952 bytes after step 2, 37,910 after step 3. Apps after step 2: counter 277,004, TodoMVC 382,751 (Joy TodoMVC: 86,725). After step 3 (typed `Ctx`): counter 295,443, TodoMVC 455,887. Step 4 made them smaller (11.3):

| App | Step 3 | Step 4, speed | Step 4, speed, release | Step 4, size | Step 4, size, release | Joy, speed / size |
|---|---|---|---|---|---|---|
| counter | 295,443 | 100,843 | 78,008 | 86,387 | 68,395 | 26,662 / 23,524 |
| TodoMVC | 455,887 | 209,660 | 178,973 | 168,058 | 144,590 | 86,716 / 81,455 |
| jsbench | | 148,290 | 123,894 | 128,094 | 109,125 | 86,100 / 78,488 (`jsbench_keyed`) |

After 11.4 (`each_sel`, quiet writes; host `host.wasm` object 53,391 to 54,654 bytes):

| App | Speed | Speed, release | Size | Size, release |
|---|---|---|---|---|
| counter | 102,607 | 79,491 | 88,065 | 69,888 |
| TodoMVC (`on_input_at`, `on_click_at`) | 212,844 | 180,605 | 171,456 | 146,927 |
| jsbench (`each_sel`) | 153,017 | 125,551 | 131,643 | 110,360 |

After step 5 (11.5). Parts 1 and 2 (the debug check, hydration) do not change the app wasm: the debug check is only in the check host, and hydration is in `runtime.js`. The experimental tasks (11.8) add one `Ctx` field and four host functions to each app:

| App | Speed | Speed, release | Size | Size, release |
|---|---|---|---|---|
| TodoMVC at `ba1e73c` (debug check in the check host) | 217,272 | 180,605 | 175,535 | 146,927 |
| TodoMVC after step 5 | 218,161 (+889) | 181,495 (+890) | 176,425 (+890) | 147,818 (+891) |
| counter after step 5 (at `ba1e73c`: 107,035 speed) | 107,672 | 80,127 | 92,766 | 70,509 |

The check host object is 62,737 bytes at `ba1e73c` (release host 54,654, so the debug check is 8,083 bytes of the check host), and 63,831 / 55,748 after step 5. At `ba1e73c` the release TodoMVC (180,605) is the same as after 11.4, so the debug check adds no byte to a release build.

"release" is the app without the render law check (`-Dshp-release`, the `law` package replaced by `shpadoinkle/law/release/`, `scripts/roc-build-app.sh:13`). It has no `Html.render`, so check mode reports a broken law. The browser tests need the check build.

js-framework-benchmark operations, `zig build bench` (`scripts/bench.sh`, `scripts/bench.mjs`): the Joy app `platform/tests/apps/jsbench_keyed.roc` and the block host app `shpadoinkle/examples/jsbench.roc` (same labels, seed, ids and DOM), headless Chromium, `--opt=speed`, `?nocheck`, median of 10 runs (5 for 10k rows), 2 warmup runs. "script" is the click: host and DOM writes. "total" adds forced style and layout. Time in ms:

Step 4 run (the selection used `on_click_list`):

| Operation | Joy script | Block script | Joy total | Block total |
|---|---|---|---|---|
| create 1k rows | 5.4 | 4.9 | 25.8 | 25.5 |
| replace all 1k rows | 7.8 | 5.7 | 26.1 | 26.6 |
| update every 10th row | 1.0 | 0.7 | 6.6 | 19.5 |
| select row | 0.5 | 0.6 | 16.2 | 19.5 |
| swap rows | 0.6 | 0.6 | 17.8 | 18.2 |
| remove row | 0.8 | 0.2 | 3.1 | 17.1 |
| create 10k rows | 51.2 | 46.3 | 263.3 | 247.3 |
| append 1k rows | 6.1 | 5.5 | 35.0 | 42.3 |
| clear 1k rows | 1.4 | 2.2 | 1.4 | 2.2 |

After 11.4 (`each_sel`, `on_click_select`):

| Operation | Joy script | Block script | Joy total | Block total |
|---|---|---|---|---|
| create 1k rows | 5.2 | 5.4 | 26.4 | 26.9 |
| replace all 1k rows | 7.0 | 6.3 | 25.7 | 29.3 |
| update every 10th row | 0.7 | 0.9 | 16.9 | 6.9 |
| select row | 0.6 | 0.2 | 0.7 | 18.2 |
| swap rows | 0.7 | 0.7 | 17.6 | 18.1 |
| remove row | 0.8 | 0.2 | 18.6 | 19.9 |
| create 10k rows | 55.5 | 54.2 | 242.2 | 308.9 |
| append 1k rows | 6.4 | 5.9 | 42.1 | 45.0 |
| clear 1k rows | 0.6 | 2.4 | 0.6 | 2.4 |

| Finding | Note |
|---|---|
| Script time is the same or less on the block host | Except "clear": the block host frees 1,000 blocks (cells, slot lists) and sends one REMOVE for each |
| "total" is mostly style and layout, and it is noisy | In an earlier run of the same build, Joy "update every 10th row" total was 17.0 and "remove row" 18.4. Compare "script" |
| Step 4: "select row" wrote the list (`on_click_list`), so all 1,000 rows refreshed: 3,001 hole calls, 2 DOM writes | An item read only its own row, so the selection was a flag in each row |
| After 11.4: "select row" is `on_click_select` in an `each_sel`: 7 hole calls (the selected key hole, 3 in the old row, 3 in the new row), 2 DOM writes. Script 0.6 to 0.2 ms | The model keeps the selected id (row key), as Joy does. `jsbench_test` checks the counts |
| "create" is about 0.5 ms slower after 11.4 (5.4 against 4.9; noise is about 0.5 ms) | Each row hole reads an `Html.Sel` record; `selected()` makes the row key string |

## 9. Options for later

| Option | Gain | Cost |
|---|---|---|
| Direct-style async with JSPI (`body = ctx.fetch!(url)`) | Closer to Shpadoinkle `m (a -> a)` | Prototype done in step 5 (11.8): `Html.on_click_await`, `Ctx.spawn!`, `Await.fetch!`. Chromium has JSPI (headless shell 156 in `tools/`). One task at a time |
| `from_quote` on a value type, so `text("x")` and `text(\|m\| ...)` share one name | One name for each element part | One more type in the API |
| Compile-time evaluation of `view` | Templates in the data section, no build at start | Depends on the compiler |
| Hydration | No clone on first load after SSR | Done in step 5 (11.7) |

## 10. Risks

| Risk | Mitigation |
|---|---|
| Compiler crash: a nominal type that refers to a later nominal type with a boxed function inside (nightly 2026-10-06 and 2026-10-11). Repro: `H(s) := [T(Box((s -> Str))), E(List(A(s)))]` then `A(s) := [C(Box((s -> Str)))]`, and a call through `C` | Declare the inner type first. Reported as [roc-lang/roc#12237](https://github.com/roc-lang/roc/issues/12237) |
| Value restriction (new in 2026-10-11): a generic constant is a compile error | Make it a function of `{}` (`package/Cont.roc:25`) |
| Roc ABI changes between nightlies | Regenerate glue (`platform/UPSTREAM.md`). 2026-10-06 and 2026-10-11 give the same file |
| Model captured by mistake | Rule in 6.7. A debug host can check the count |
| `Ctx` reply typing through `focus` and `each` | Done in step 1: a wrong reply type is a type error (6.8) |
| `expect` cannot call an effectful function, so `roc test` cannot run a `Ctx` handler or a subscription `Act` | `TestHost.fire_on_with!` type-checks. The browser tests of step 3 run them (11.2) |
| Shadowing: a local name equal to a method of the module type is a "duplicate definition" | Use other local names (`package/TestHost.roc`, `model` method) |
| A root handler makes all scopes dirty (412 hole calls on 100 todos) | Done in 11.4 for field writes: `on_at` (quiet) gives 11. A root handler that writes a list and a field (TodoMVC "add") still calls all holes |
| A wrong `on_at` lens (it reaches a list an `each` shows) skips changed items | Rule 6.7. The debug check reports it in check mode (11.6) |
| A wrong `focus_keyed` key | The debug check reports it in check mode (11.6) |
| The debug check only sees what the run did: a wrong lens that changes nothing in this run is not reported | Run the browser tests in check mode. A test of each path shows it |
| HTML parser changes the template (`<table>` adds `<tbody>`, `<p>` closes before a block element), so ref paths are wrong | Not handled. Build such templates with DOM calls, or check the parsed paths at `TEMPLATE`. Hydration sees the same parser: a server DOM that does not match makes it mount from the templates (11.7) |
| Hydration needs the same model on the server and in the browser: the same `init!` and flags | The build renders with `start` and `render_static` (`scripts/prerender.mjs`). Effects of `init!` do not run there. A release build has no static render, so its page has no server HTML |
| A text value with `\r` or a leading newline in `<pre>` or `<textarea>` parses to other text | The hole value is not the start of the server text, so hydration mounts from the templates |
| JSPI keeps the wasm stack of a waiting task, but not the shadow stack in linear memory (`__stack_pointer`). Two waiting tasks would overlap | `runtime.js` runs one task at a time (`runTask`, `shpadoinkle/www/runtime.js:651`). Calls that do not wait run in the meantime: they nest below the waiting frames |
| A task that captures the model of the click writes an old model at the end | The task gets no model (`Await => (s -> s)`). The write is applied to the model at the end. The await test checks that a count written meanwhile stays |
| JSPI is in Chromium (137 and later) and not in all browsers | Without `WebAssembly.Suspending` the wait gives status 0 and the runtime drops the task with an error. Experimental |
| App wasm is larger than Joy (TodoMVC 145 KB to 210 KB against 81 KB to 87 KB, 8.4) | Step 4 removed the boxy runtime and the Roc template compiler (11.3). The rest is the app code inlined at each call site of a lambda set, and the lowering. Keep one call site for each kind of function |
| Boxy runtime: `Box.unbox` of a function (or of a value that holds functions) in Roc code adds about 105 KB to 120 KB (nightly 2026-10-11) | Roc only makes boxed functions; the host calls them (`callErased`, `shpadoinkle/host/host.zig:273`). Roc tests may unbox, an app may not. Check the size after a change to `Template.roc` or `main.roc` |
| Lambda-set dispatch is inlined at each call site, so a second call site of the same function type copies the dispatch code | One call site for each kind (`holes_of`, `package/Html.roc:412`; one `group`, `Template.roc:105`). LLVM inlining is not stable: a change that removes code can make the app larger, so measure each change |
| A destructured tuple or record keeps its fields shared, so a write to a destructured value copies it | Pass the value to a continuation (`take!`, `package/Html.roc:133`). `copies_test` finds it (11.3) |
| A constant list (for example `List.repeat(0, 50_000)` with a constant size) is static data with refcount 0, so its first write copies it | Build large lists from run-time data (`shpadoinkle/examples/copies.roc:21`). Only the first write copies |
| `on_list` refreshes all items of the list (3,001 hole calls on 1,000 rows, 8.4) | Use it only for a write that must change other items. For a selection use `each_sel` (7 hole calls). An item handler (`on_click`) refreshes one item |
| A field read of a record that a function only reads (`f(w.item)`, `{ ..w, item: f(w.item) }`, a destructured argument) keeps the field shared, so a write to it copies (nightly 2026-10-11) | `match w { { item, sel, key } => ... }` gives an unshared item (`sel_map`, `package/Html.roc:371`). `copies_test` checks `Html.Sel.map` |
| Each `Attr` variant adds about 2.5 KB of app wasm | Keep few variants: handler kinds are one `On` with a mode (11.4) |
| A modal `<dialog>` gets `open` from `showModal`, which the static render does not have | The view also sets `open` with `bool_of` (7.1). The same applies to other DOM state an effect changes |
| Debounce keys are global, as in Joy | Use a key with the item id in an `each` |
| A subscription that fires for a freed block is dropped without a count | `UNSUB` stops the source first. `app.subs()` counts the running sources for tests |
| `app.sendPort` in an `onPort` handler runs the host again inside `runEffects` | The effect list is read before the loop, so it works. Do not depend on the order |
| Lifting in the package keeps the old value for a fallback. That can make a nested write copy (5.1) | Done in step 4: `copies_test` measures it with 400 KB lists. `?? xs` does not copy; the `_ => a` fallback and the step 3 `lift_act_with` (read, then `over`) did. Both are gone (11.3) |
| A failed `assert!` in roc-playwright 0.11.1 waits until the runner timeout (120 s), so a failed browser test shows as TIMEOUT | Read the test name. The suite still fails |
| Block handles have a 20-bit index and a 12-bit generation | A late event for a slot reused 4096 times can reach the wrong block. Widen when needed |

## 11. Plan

| Step | Work | Done when |
|---|---|---|
| 1 | Package `Html` with the types in 6.2, `Lens`, the combinators, the static backend, the test backend. Add `Ctx` and check reply typing through `focus` and `each` | `roc test` passes the render law on TodoMVC. Done (6.8) |
| 2 | New platform `shpadoinkle/` with the contract in 8.1. Split shared host code from `platform/host/host.zig` into modules. Write the block host | `apps/calculator` and TodoMVC run. Harness checks the render law after each dispatch. Done (8, 11.1) |
| 3 | Effects as `Ctx` methods on private hosted functions. Subscription nodes | Joy effect tests ported pass. Done (7, 11.2) |
| 4 | Wasm size, copies in lifting, benchmark: js-framework-benchmark operations on the Joy host and the block host | Numbers in this document. Done (8.4, 11.3) |
| 4b | Selection (`each_sel`) and quiet writes (`on_at`), so "select row" and new-todo typing do not refresh the list | Numbers in this document. Done (11.4) |
| 5 | Debug check of the conventions, hydration, then direct-style async | Done (11.5 to 11.8). Direct-style async is an experimental prototype |

### 11.1 Step 2 result

| Check | Result |
|---|---|
| `tools/zig/zig build test` | Pass: roc expects 74 (Joy platform), 97 (package), 13 (Shpadoinkle platform); Zig unit tests 5 (`keyed.zig`) and 5 (`hostlib`); Joy node harness 443/443; Joy calculator 5/5 |
| `tools/zig/zig build e2e` | Pass: Joy 28/28, then Shpadoinkle 18/18 (counter, calculator, blocks, and the 15 Joy TodoMVC tests run against the block host, each with a render law check) |
| Render law | Holds after each dispatch in all browser tests and in the 8.4 run |

The Shpadoinkle browser tests: `shpadoinkle/tests/e2e/` (`counter_test.roc`, `calculator_test.roc`, `blocks_test.roc` on `shpadoinkle/examples/blocks.roc`) and `shpadoinkle/examples/todomvc/tests/` (copies of `platform/examples/todomvc/tests/`; `TodoPage.close!` checks the law). The TodoMVC app sets the checkbox state from `change`, because roc-playwright `check!` sends `change`, not `click`.

Break checks (each one reverted after the run):

| Break | Test that fails |
|---|---|
| A refreshed text or attribute cell keeps its old value (`runHole`, `host.zig:333`) | `blocks_test`: `Mismatch(ItemWrite)`. TodoMVC `edit_test`: fails (TIMEOUT, see 10) |
| Refresh every item, not only the hot item (`reconcile`, `hot = null`) | `blocks_test`: `Mismatch(ItemWriteCalls, "28")`, wants 13 |
| No `focus_keyed` sibling skip (`refreshSlot`) | `blocks_test`: `Mismatch(KeyedSkip, "28")`, wants 27 |
| No live and generation check for a reply (`liveBlock`) | `blocks_test`: `Mismatch(ReplyDropped, "0")` |
| No MOVE for items off the LIS (`reconcile`) | `blocks_test`: `Mismatch(Reverse, "i0:0 i1:0 i2:0 i3:0")` |
| Adjacent static texts are separate nodes (`Template.roc`, `walk_node`) | `roc test`: the adjacent-text expect |
| `markStay` marks nothing (`hostlib/lis.zig`) | `zig build test`: 4 `lis` tests, and `keyed.zig` tests |

What step 3 needed to know (state after step 2; step 3 replaced it, see 7 and 11.2):

| Topic | State after step 2 |
|---|---|
| `Ctx` | `ctx_for(block)` in `shpadoinkle/platform/main.roc:71` builds `Ctx` on the hosted `Host.send!(block, kind, arg, reply)`. Replace it with typed hosted functions, one for each effect, behind `Ctx` methods (section 7) |
| Replies | `roc_send` (`host.zig:626`) keeps `(block handle, reply)`. JS calls `reply(id, ptr, len)`; `reply` (`:693`) finds the block, sets its env and origin, calls `roc_reply`, refreshes. A removed block: `roc_drop_reply`, `stat_dropped` + 1 |
| Effect queue | `[reply id, kind, arg]` host copies, `effects_ptr/len/clear`. `runtime.js` `runEffects` knows only `after` and `http_get` |
| Subscriptions | `Tmpl.subs` has `{ kind, arg, fn }` for each template. Start them in `mountBlock` and stop them in `freeBlock` (`host.zig:216`, the one place where a block dies). `fn` is an `Out.Fn`, so it needs an entry point like `roc_handle` for `Fn` (or compile subs to `Act`s in `Template.roc`) |
| Replies of `init!` | Go to the root block, handle 0 |

### 11.2 Step 3 result

| Check | Result |
|---|---|
| `tools/zig/zig build test` | Pass: roc expects 74 (Joy platform), 101 (package), 20 (Shpadoinkle platform); Zig unit tests (`keyed.zig`, `hostlib`); Joy node harness 443/443; Joy calculator 5/5 |
| `tools/zig/zig build test -Dsmall-buffers` | Pass, same counts |
| `tools/zig/zig build e2e` | Pass: Joy 28/28, then Shpadoinkle 27/27 |
| `tools/zig/zig build e2e-shp -Dsmall-buffers` | Pass: 27/27 (effect queue and op buffer grow on each update) |
| Render law | Checked at the end of each new test (`Browser.law!`). It held after each update |
| Wrong reply type | Type error (7.1) |

Joy effect tests ported to the block host. Each Joy test is in `platform/tests/e2e/`. Each new test is in `shpadoinkle/tests/e2e/`, its app in `shpadoinkle/examples/`:

| Test | App | What it adds to the Joy test |
|---|---|---|
| `time_test.roc` | `time.roc` | Pause hides the `show` branch of the `every` node: `app.subs()` is 0 |
| `debounce_test.roc` | `debounce.roc` | `cancel!` in the 200 ms window: no search (Joy tests it only in the fake DOM) |
| `http_test.roc` | `fetch.roc` | POST with a body and a header (`/echo`), a request that does not complete, a timeout (`/slow`) |
| `keyboard_test.roc` | `keyboard.roc` | Hidden subscriptions: `app.subs()` is 0 |
| `ports_test.roc` | `ports.roc` | A port subscription with a `Ctx` (`on_port_with`): it logs and sends |
| `navigation_test.roc` | `navigation.roc` | `init!` reads the query from `current_url!` (Joy uses flags), also on a deep link |
| `modal_test.roc` | `modal.roc` | The dialog is a real modal (`:modal`) |
| `upload_test.roc` | `upload.roc` | `digest!` on bytes from Roc (sha256 of "abc") |
| `subs_test.roc` | `subs.roc` | New: subscriptions in `each` items (also after a move), in a `show` branch and in a `switch` branch stop when their block goes |

Joy tests not ported: `counter`, `input`, `pointer`, `stop_propagation` and `stack_canary` test no effect. The block host has no pointer events, `stopPropagation` or stack canary check yet.

Break checks (each one reverted after the run; a failed `assert!` shows as a timeout, see 10):

| Break | Test that fails |
|---|---|
| No `UNSUB` in `freeBlock` (`host.zig:220`) | `subs_test`: `Mismatch(HiddenShow, "4")`. `time_test`: `SubStillRunning("1")`. `keyboard_test`: `SubStillRunning("3")`. `ports_test` passes: the host drops a fire for a freed block (`liveBlock`), so only the source count shows the leak |
| A subscription runs with the env of the root, not of its block (`runAct`, `host.zig:622`) | `subs_test`: `ItemsDoNotTick` (the item handler crashes on a stale index) |
| A new `debounce!` does not stop the old timer (`runEffects`, `runtime.js`) | `debounce_test` (timeout: 3 searches) |
| `cancel!` does nothing | `debounce_test` (timeout) |
| A timeout reports status 0 (`http`, `runtime.js`) | `http_test` (timeout: "never completed", not "timed out") |
| No response headers (`reply_http_for_host`, `main.roc:157`) | `http_test` (timeout: "no header") |
| `show_modal!` does not call `showModal` | `modal_test` (timeout) |
| `port_send!` does nothing | `ports_test`: `OutgoingPortWrong("")` |
| File id and size swapped in the file event data (`fileData`, `runtime.js`) | `upload_test` (timeout) |
| `current_url!` never replies | `navigation_test` (timeout) |
| No `popstate` listener for `on_url_change` | `navigation_test` (timeout) |
| No key filter for `keyboard(event, keys, ...)` | `keyboard_test` (timeout: Escape count) |

What step 4 should know:

| Topic | Note |
|---|---|
| App size | `--opt=speed`: counter 277,004 to 295,443 bytes, TodoMVC 382,751 to 455,887 in step 3 (Joy TodoMVC 86,627). Suspect `Ctx.zoom`: a record of 14 closures, made again for each part type that `lift_act_with` sees. A check: build TodoMVC with a `Ctx` of one field |
| Copies in lifting | Still open: `?? xs` in the `each` lens (`package/Html.roc:116`) and `_ => a` in `lift_act` (`:293`) |
| Effects in a benchmark | Effects do not run in the update path. A handler that starts none costs one `Ctx` record (`ctx_for`) for each handler call |
| Check mode | Each subscription fire is an update with a law check. Use `?nocheck` for timing |

### 11.3 Step 4 result

| Check | Result |
|---|---|
| `tools/zig/zig build test` | Pass: roc expects 74 (Joy platform), 102 (package), 15 (Shpadoinkle platform); Zig unit tests (`keyed.zig`, `compile.zig` 7, `hostlib`); Joy node harness 443/443; Joy calculator 5/5 |
| `tools/zig/zig build test -Dsmall-buffers` | Pass, same counts |
| `tools/zig/zig build e2e` | Pass: Joy 28/28, then Shpadoinkle 29/29 (new: `copies_test`, `jsbench_test`) |
| `tools/zig/zig build e2e-shp -Dsmall-buffers` | Pass: 29/29 |
| `tools/zig/zig build bench` | Runs (8.4). Not part of `e2e`; it uses the same ports |

Wasm size. Each row is one change, measured on the check build with `--opt=speed`, in bytes:

| Change | Counter | TodoMVC | Cause found |
|---|---|---|---|
| Step 3 | 295,443 | 455,887 | |
| No `Box` in the package. Holes, handlers and replies are boxed wrappers that the host calls (`callErased`) | 129,955 | 259,220 | `Box.unbox` of a function in Roc code pulls in the boxy runtime (10). Joy also has a `Box` of a function, but only the host calls it |
| One function type for each hole kind (`Out.Text`, `Out.Flag`, `Out.Keys`), no `Out` tag union | 128,856 | 247,869 | Each call matched on `Out` |
| Reply types split by payload | 128,864 | 244,859 | |
| Style holes joined in the host, not in Roc | 124,001 | 226,244 | |
| `Html.render` with one call site for each kind (`holes_of`, `resolve`) | 128,282 | 206,844 | Lambda-set dispatch is inlined at each call site (10) |
| `take!` and `put` in the zooms, `on_list` | 131,517 | 218,603 | Needed for the copy fixes and the benchmark |
| Template compiler in Zig: Roc lowers to flat ops (8.2) | 100,843 | 209,660 | The Roc compile was the base cost: the counter is 46 KB of code without the view, 64 KB with it |
| Same, release build (no `Html.render`) | 78,008 | 178,973 | The static render is only for the law check |
| Same, release build, `--opt=size` | 68,395 | 144,590 | |

The host grew from 39,204 to 53,391 bytes (object file, `compile.zig`: +9 KB of code). TodoMVC is below 150 KB only as a release build with `--opt=size`. Joy TodoMVC is 81,455 bytes at `--opt=size`. Most of the rest is app code: the handler, hole and lens code of the app is inlined into a few large functions (the largest is 15 KB in TodoMVC), and `roc_boxy_init_embedded` is 10.7 KB in both hosts. A try with one box call site for each kind in `Template.lower` made the counter 3 KB larger, so it was reverted.

Copies. `shpadoinkle/examples/copies.roc` has lists of 50,000 numbers (400 KB). The host counts the bytes Roc allocates in each handler or reply (`ROC_BYTES`, `hostlib/alloc.zig:193`; `stat_write`, `shpadoinkle/host/host.zig:670`). `shpadoinkle/tests/e2e/copies_test.roc` wants less than 4 KB after a root handler, a `focus` handler, an item handler, an item handler with a `Ctx` and an item reply.

| Place | Finding | Fix |
|---|---|---|
| `?? xs` in the `each` zoom (step 3 `Html.roc:116`) | No copy: putting it back passes the test | None needed. The zoom now uses `update_at` (`package/Html.roc:290`) |
| The old list kept alive for a fallback (`if ... else xs`) | Copy: `Copied(Item, "400120")` | `update_at` crashes on a stale index, so nothing keeps the list |
| `_ => a` in `lift_act` (the old model when a handler gives no `New`) | Copy: `Copied(Focus, "400040")` | `Out.Fn` gives the model, so there is no fallback |
| `lift_act_with` read the part, then wrote it with `over` | Copy: `Copied(ItemCtx, "400040")` | `take!` takes the item out of the list (swap to the end, drop), `put` puts it back (`package/Html.roc:133`) |
| `take!` that gives a tuple `(s, part)` | Copy: `Copied(ItemCtx, "400144")`: a destructured tuple keeps its fields shared (10) | Continuation style: `take!(s, env, d, \|s1, part\| ...)` |
| `ctx_for` for each handler | A `Ctx` record is built only for a `With` handler (`group`, `shpadoinkle/platform/Template.roc:105`). A lambda-set record does not allocate. A pure handler allocates 16 to 40 bytes | |
| Constant lists in the test app | The first write copied a static list (10) | `copies.roc` builds the lists from the flags |

Break checks (each one reverted after the run):

| Break | Test that fails |
|---|---|
| Keep the old list for a fallback in the `each` zoom | `copies_test`: `Copied(Item, "400120")` |
| `_ => a` fallback in a `focus` handler | `copies_test`: `Copied(Focus, "400040")` |
| Step 3 `lift_act_with` (read, then `over`) | `copies_test`: `Copied(ItemCtx, "400040")` |
| `take!` gives a tuple | `copies_test`: `Copied(ItemCtx, "400144")` |
| No `UNSUB` in `freeBlock` | `ports_test`: `SubStillRunning("1")` (it now reads `app.subs()`; in step 3 it passed) |
| No list-scope origin for an `on_list` handler (`runAct`, `host.zig:696`) | `jsbench_test`: `Mismatch(SelectMoves, "2,4")` |
| No list path for `OnUp` in `TestHost` | `roc test package/main.roc`: the `on_list` expect |
| Adjacent static texts are separate nodes (`compile.zig`, `node`) | `zig build test`: 1 `compile.zig` test |
| Style holes not last (`compile.zig`, `element`) | `zig build test`: 1 `compile.zig` test |

`blocks_test` counts changed with the style holes (one hole for each style property): item write 29 calls (was 28), hot item 14 (was 13), keyed skip 28 (was 27).

Deviations from the step 4 task:

| Deviation | Reason |
|---|---|
| The block host jsbench app keeps a `selected` flag in each row and selects with `on_click_list`. Joy keeps the selected id in the model | An item reads only its own item (6.6). Same DOM and ids, so `check_jsbench.mjs` facts hold (`jsbench_test`) |
| `bench_phase_ms` is not wired in the block host | The page measures "script" and "total" itself (`scripts/bench.mjs:48`); the block host has one phase |
| The release flavor uses `--replace-dep` on the `law` package | A platform cannot choose a package at build time. The browser tests need the check build |
| The 150 KB TodoMVC target holds only for the release build with `--opt=size` | See the size table |

What step 5 should know:

| Topic | Note |
|---|---|
| Hydration | Templates are built in the host now (`compile.zig`). Hydration can adopt server nodes by the same `refs` paths. `Html.render` and the host must give the same HTML: the render law checks it |
| Direct-style async | A handler is a boxed function called from the host (`callErased`). A JSPI suspend inside it must keep the model unique: the host holds no extra reference during the call |
| Size | Measure each change on the release and check builds. Never unbox a function in app code |

### 11.4 Selection and quiet writes

Two cases refreshed too much after step 4: js-framework-benchmark "select row" (3,001 hole calls, because each row kept a `selected` flag and `on_click_list` wrote the list) and a root handler (TodoMVC new-todo typing, 412 hole calls for 1 DOM write).

| Problem | Design | Why |
|---|---|---|
| A: selection | `each_sel(lens, key, sel, item)`: the selected key is in the model behind `sel : Lens(s, Str)`. The item template reads `Html.Sel(a)` (`package/Html.roc:37`): `item()`, `selected()`, `map(f)`. The host calls the selected key hole one time for each refresh of the slot and keeps the last key in the slot (`selChanged`, `shpadoinkle/host/host.zig:614`). When it changes, the items with the old and the new key refresh (`inFan`, `:628`) | As Solid `createSelector`: O(1) holes. The meaning stays in Roc: `selected()` compares the item key with the selected key, so `Html.render` and the render law need no change |
| A: write the selection | `on_click_select({})` in the item. `each_sel` lifts it to a handler with mode "up" and "quiet" that writes `sel` with the item key (`package/Html.roc:468`) | The write changes no list, so no keys call and no item refresh except the selection fan-out |
| A: no selection write through an item | `Html.Sel` is opaque: only `each_sel` makes one, and `map` keeps the selection | Types-enforced (6.7). `on_click_select` has type `Attr(Html.Sel(a))`, so it is a type error outside an `each_sel` item |
| B: root field writes | `on_at(lens, event, f)`, `on_input_at`, `on_click_at` (`package/Html.roc:142`-`:150`): a quiet handler. The refresh does not call keys holes and visits only the items on the origin path (`reconcile`, `host.zig:640`; `TestHost.roc:287`) | General: no restructure, no keys. Works at any depth (an `on_at` in an item refreshes that item). The lens must not reach a list an `each` shows (convention, 6.7) |
| B: other options | Not taken: `focus_keyed` on the draft and the list (the new-todo input has a root `keydown` handler for "add", so the element would be in two scopes); an equality guard on the keys (unsound: "toggle all" keeps the keys); a list identity check (an in-place write keeps the pointer) | |

Results:

| Event | Before | After |
|---|---|---|
| jsbench "select row" (1,000 rows) | 3,001 holes, 2 DOM writes, 0.6 ms script | 7 holes, 2 DOM writes, 0.2 ms script |
| TodoMVC type in new-todo (100 todos) | 412 holes (408 in the browser), 1 write | 11 holes, 1 write |
| TodoMVC click the current filter | 412 holes | 11 holes |
| TodoMVC add one item | 416 holes (412 in the browser), 10 writes | Same: a root handler that writes the list |
| Wasm, speed check build: TodoMVC / jsbench | 209,660 / 148,290 | 212,844 / 153,017 |
| Wasm, size release build: TodoMVC / jsbench | 144,590 / 109,125 | 146,927 / 110,360 |

| Check | Result |
|---|---|
| `tools/zig/zig build test` | Pass: roc expects 74 (Joy platform), 109 (package), 16 (Shpadoinkle platform); Zig unit tests (`compile.zig` 9, `keyed.zig`, `hostlib`); Joy node harness 443/443; Joy calculator 5/5 |
| `tools/zig/zig build test -Dsmall-buffers` | Pass, same counts |
| `tools/zig/zig build e2e` | Pass: Joy 28/28, Shpadoinkle 29/29 |
| `tools/zig/zig build e2e-shp -Dsmall-buffers` | Pass: 29/29 |
| `tools/zig/zig build bench` | 8.4 |

New tests: 5 expects in `package/TestHost.roc` (`:681`-`:734`), 2 in `package/TodoMvc.roc` (`:328`, `:335`), 1 in `Template.roc` (`:184`), 2 Zig tests in `compile.zig` (`:467`, `:480`). Browser: `blocks_test` (quiet write: 9 calls, 1 op; a quiet write in an item), `jsbench_test` (select: 7 calls, 2 ops), `copies_test` (`on_click_at`, an `Html.Sel` item write, with a `Ctx`, and a select stay below 4 KB).

Wasm size. Measured on the old TodoMVC app (no `on_at`) to see the package cost:

| Change | Old TodoMVC app | Cause |
|---|---|---|
| Step 4 | 209,660 | |
| `each_sel`, `OnAt`, `Select`, `OnSelect` as `Attr` variants, `at(lens, attr)` | 222,052 | Each `Attr` variant is one more arm in each `lift_attr` instance |
| Handler kinds merged into `On(event, mode, f)` | 212,053 | |
| `at(lens, attr)` replaced by `on_at(lens, event, f)` | 212,053 (the TodoMVC app with it: 222,199 to 212,844) | `at` made a new `lift_attr` instance, with `Ctx.zoom`, for each part type |
| No `on_list` in an `each_sel` item | jsbench 155,094 to 153,017 | The list of `Html.Sel` values was wrapped and unwrapped |

Break checks (each one reverted after the run):

| Break | Test that fails |
|---|---|
| No selection fan-out in the host (`selChanged` keeps the first key) | `jsbench_test`: `Mismatch(SelectMoves, "2")` |
| Quiet ignored in the host (`runAct`: `refreshAll(false)`) | `blocks_test`: `Mismatch(QuietCalls, "30")`; `jsbench_test`: `Mismatch(SelectCalls, "3002")` |
| A quiet refresh skips the hot item (`reconcile`, `host.zig:640`) | `blocks_test`: `Mismatch(QuietItem, "i1:0 i2:100 i3:1")` (before this test was added, no browser test failed) |
| `sel_map` with field access (`{ item: f(w.item), .. }`) | `copies_test`: `Copied(SelItem, "400176")` |
| Quiet when any handler of the event is quiet (`compile.zig:301`) | `zig build test`: 2 `compile.zig` tests |
| `EACH_SEL` not skipped under a void element (`compile.zig`, `skip`) | `zig build test`: the `each` with a selection test |
| Mode ignored in lowering (always code 20, `Template.roc:85`) | `roc test shpadoinkle/platform/main.roc`: 2 expects |
| `TestHost` breaks | 6.8 break check table |

Deviations:

| Deviation | Reason |
|---|---|
| The selection is a `Lens(s, Str)` (the row key), not `s -> Str` | `on_select` must write it. jsbench keeps `selected : Str`, the row key, not a `U64` id |
| Not `at(lens, attr)` but `on_at(lens, event, f)` | 10 KB less app wasm (size table) |
| No `on_list` in an `each_sel` item (a crash at build) | 2 KB less wasm. Use the selection |
| TodoMVC "add one item" still calls all holes | It writes the list and the draft. A quiet write must not change a list |

Open issues:

| Issue | Note |
|---|---|
| A root handler that writes the selection (keyboard up and down) is not quiet | Add `on_at(sel_lens, ...)`: it is quiet, and the `each_sel` fan-out runs, as for `on_select` |
| Quiet writes and keyed scopes are conventions | Done in step 5: the debug check of the check host reports both (11.6) |
| The fan-out finds the old and new items with a linear key scan in the host | Host memory only, no Roc calls. A key index would make it O(1) |
| Replies and subscriptions are never quiet | A reply of an `on_at` handler with a `Ctx` refreshes as a normal write |

### 11.5 Step 5 result

| Part | Result | Section |
|---|---|---|
| Debug check of the conventions the types do not enforce | Done. Check host only. A broken promise is one line in `app.promises` | 11.6 |
| Hydration | Done. A runtime flag (`hydrate: true`); the build renders the page with the app wasm | 11.7 |
| Direct-style async with JSPI | Experimental prototype: `Html.on_click_await`, `Ctx.spawn!`, `Await.fetch!` | 11.8 |

| Check | Result |
|---|---|
| `tools/zig/zig build test` | Pass: roc expects 74 (Joy platform), 109 (package), 16 (Shpadoinkle platform); Zig unit tests (`compile.zig`, `keyed.zig`, `hostlib`); Joy node harness 443/443; Joy calculator 5/5 |
| `tools/zig/zig build test -Dsmall-buffers` | Pass, same counts |
| `tools/zig/zig build e2e` | Pass: Joy 28/28, Shpadoinkle 32/32 (new: `promises_test`, `hydrate_test`, `await_test`) |
| `tools/zig/zig build bench` | Runs (8.4) |
| Wasm size | 8.4, "After step 5" |

### 11.6 Debug check of the conventions

The rules of 6.7 that the types do not enforce are checked by the check host (`shpadoinkle/platform/targets/wasm32/host.wasm`). `build.zig:51-73` builds the block host two times: with `debug = true` (the check host) and `debug = false` (the release host, `shpadoinkle/platform/targets/release/wasm32/host.wasm`). The release platform `shpadoinkle/platform/release.roc` is made from `main.roc` (`releasePlatform`, `build.zig:185`) without the exports `debug_on` and `debug_report`.

| Promise | When the host checks | Line in `app.promises` |
|---|---|---|
| Keys of an `each` are unique | At each keys call (mount and reconcile): `dbgKeys` (`shpadoinkle/host/host.zig:1234`), `keyed.firstDuplicate` (`shpadoinkle/host/keyed.zig:104`) | `broken promise: each keys: key "k0" is at items 0 and 2. ...` |
| A quiet handler writes no list an `each` shows | After a quiet refresh: `verify` (`host.zig:1276`) calls each hole and keys hole again and compares with the cells and items. A difference in a scope the quiet refresh skipped names the handler | `broken promise: quiet handler: the "click" handler (...) wrote a list that an each shows: the item count of an each changed from "2" to "3"` |
| `focus_keyed` lenses are disjoint | After a refresh that skipped a keyed sibling (`DBG_SKIP`, `host.zig:606`): the same `verify`. A difference in the skipped scope names the writer and the skipped key | `broken promise: focus_keyed: a write in scope "x" skipped scope "y", but it changed. ...: a hole changed from "y=0" to "y=1"` |

| Choice | Reason |
|---|---|
| Compare with fresh hole calls, not with a second full refresh | The cells are the state of the DOM. `verify` writes no op and keeps `stat_calls`, so the cost numbers of the tests stay the same |
| Only the first broken promise of an update | One cause gives many stale cells. The first line names the cause |
| Only in check mode (`debug_on`, `runtime.js:799`) | The check calls each hole again after a quiet or keyed refresh. That is the full refresh the quiet write avoids |
| Not in the release host | `if (DEBUG)` is comptime false there. The release TodoMVC is the same size as before the check (8.4), has no `debug_*` export and no "broken promise" string (the check build has both) |

Test: `shpadoinkle/examples/promises.roc` breaks each promise on purpose (a button for each). `shpadoinkle/tests/e2e/promises_test.roc` wants the exact line for each, and no line after a correct update. The correct apps report none: `Browser.law!` and `TodoPage.close!` fail on any line, so `blocks_test`, `jsbench_test`, `copies_test`, the TodoMVC tests and the other tests check it.

Break checks (each one reverted after the run):

| Break | Test that fails |
|---|---|
| No duplicate key check (`dbgKeys` returns at once) | `promises_test`: `Mismatch(DupCount, "0")` |
| No `verify` after a quiet refresh (only after a keyed skip) | `promises_test`: `Mismatch(QuietCount, "1")` |
| A keyed skip does not set `DBG_SKIP` | `promises_test`: `Mismatch(KeyedCount, "2")` |
| `verify` reports equal values (a false promise) | `blocks_test`: `RenderLaw("promises: broken promise: host: a refreshed scope is stale: a hole changed from \"red\" to \"red\" ...")`. TodoMVC `add_test`: `RenderLawBroken("promises: ...")` |

### 11.7 Hydration

The page holds the static render of the model. The runtime adopts those nodes instead of cloning the templates. The host does not change: it mounts as usual, and `runtime.js` reads the ops of the first update in two passes.

```
build:   app.wasm --start, render_static--> build/<opt>/hydrate.html      scripts/prerender.mjs
serve:   www/index.html <!--ssr--> := hydrate.html                         shpadoinkle/www/serve.mjs:81
browser: mount({ hydrate: true })
  start -> ops (TEMPLATE, CLONE, TEXT, ...)
  pass SCAN: make templates, keep CLONEs and TEXT values, no DOM          runtime.js:165 (run), :325 (hydrateFrom)
  adoptBlock(root block, root.firstChild): walk the template next to the server DOM   :351, :359
  pass ADOPTED: as usual, but CLONE does nothing                           :165
  no match: clear the root, pass APPLY (clone as usual)
```

| Template node | Server DOM | Adoption |
|---|---|---|
| Element | The same tag | Kept. Its ref gets the server node. Then its children |
| Static text | Text that starts with it. The parser joined it with the text of a hole next to it | `splitText` at the template length. The first part is kept |
| Text hole (`<!---->`) | Text that starts with the hole value (from the TEXT op) | `splitText` at the value length. An empty value has no server node: a comment goes in, and the TEXT op replaces it, as at mount |
| Slot anchor (`<!---->`, no TEXT op) | The children of the slot, then nothing | Adopt the child blocks (the CLONEs with this anchor as `before`, in order), then add a new anchor comment after them |

| Choice | Reason |
|---|---|
| Adoption in `runtime.js`, not in the host | The host already gives the template paths, the clone order and the hole values. No wasm byte is added |
| The server HTML is `Html.render`, not a special form with markers | The render law already makes the live DOM equal to `Html.render`. The hole values from the TEXT ops split the joined text exactly |
| Build-time render with the app wasm (`start`, then `render_static`) | No native Roc program. The same `init!` and view as in the browser. `build.zig:92-102` runs it for each directory example whose `www/index.html` has `<!--ssr-->` |
| A mismatch mounts from the templates | Parser quirks (10) or a different model give a correct page, only without adoption. `app.hydration.error` names the template path |

Test: `shpadoinkle/examples/hydrate/` (the view has static text next to a hole, two holes next to each other, an empty hole, text before an `each`, `show`, `switch`, `focus_keyed`, a property hole, styles and a subscription). `shpadoinkle/tests/e2e/hydrate_test.roc`:

| Step | Check |
|---|---|
| Load | `app.hydration.hydrated` is true. The 23 elements are the same nodes as before `mount` (`serverNodes`, recorded by a classic script in the page). The first text node of `#hello` is the same node, split into "Hello, ", "Ada", "!" |
| Events | Item write, typing (quiet), add, `show` toggle, `switch`, `focus_keyed`, reverse, then a `show` before the items mounts at its anchor |
| End | The adopted elements that are still in the view are the same nodes. Render law: 10 checks, no broken promise |
| `?mangle` | The page removes one server node. `hydrated` is false, the error is "no <p> at template path 0.1", and the app works from the templates |

Break checks (each one reverted after the run):

| Break | Test that fails |
|---|---|
| Clone after a match (no adoption) | `hydrate_test`: `Mismatch(SameNodes, "false")` |
| No split of the hole text | `hydrate_test`: `Mismatch(Hydrated, "false")` (the next node does not match) |
| No split of the static text | `hydrate_test`: `Mismatch(Hydrated, "false")` |
| No new anchor: the node after the slot is the anchor | `hydrate_test`: `Mismatch(ShowBeforeItems, "")`. Before the `show` before the items was in the view, no test failed |

Size: no change in the app wasm or the host (8.4). Open: a time measurement of a hydrated mount against a cloned mount on a large page.

### 11.8 Direct-style tasks with JSPI (experimental)

The headless Chromium in `tools/` (headless shell 156.0.8078.4) has `WebAssembly.Suspending` and `WebAssembly.promising`. A probe module gave the right result through a suspending import. The Roc wasm link keeps an undefined host symbol as an `env` import, so the host can call a JS function that waits.

```roc
el("button", [on_click_await(|aw| {
	first = aw.fetch!("/quote") ?? "none"          # waits in place
	r = aw.request!("POST", "/echo", first.to_utf8())
	|s| { ..s, chain: Str.from_utf8_lossy(r.body) }  # the write, applied at the end
})], [text("chain")])
```

| Part | Location |
|---|---|
| `Await` (opaque, one primitive `http!`): `fetch!`, `request!` | `package/Await.roc` |
| `Ctx.spawn!(task!)` with `task! : Await => (s -> s)`; `Ctx` field `send_task!`, lifted by `Ctx.zoom` | `package/Ctx.roc:120`, `:25`, `:167` |
| `Html.on_click_await(task!)`: an `on_click_with` that spawns the task | `package/Html.roc:122` |
| `ctx_for`: `Host.task!` with a box that runs the task with `Await.new(Host.await_http!)` and boxes the reply | `shpadoinkle/platform/main.roc:87`-`:95` |
| Host: `roc_task` keeps the task as a reply (kind `task_fn`), effect `TASK` (15). `run_task` calls it and keeps its reply (kind `task`). `roc_await_http` calls the import `js_await_http`. `finish_task` applies the reply as a `reply_*` does | `shpadoinkle/host/host.zig:946`-`:1001` |
| Runtime: `imports` (a `WebAssembly.Suspending` wait), `runTask` (`WebAssembly.promising(run_task)`, then `finish_task`, one task at a time), `awaitHttp` | `shpadoinkle/www/runtime.js:58`, `:651`, `:673` |

```
click -> on_click_await handler (sync): ctx.spawn!(task) -> roc_task: effect TASK id
runEffects -> runTask(id): promising(run_task)(id)
  run_task -> task(aw) -> aw.fetch! -> roc_await_http -> js_await_http (Suspending) ... wasm stack waits
      other events, replies and subscriptions run meanwhile (the task has no model)
  fetch done -> body via js_alloc -> wasm resumes -> task gives |s| ... -> kept under id
then finish_task(id) -> the reply with the model and env of that time -> refresh from the root
```

| Choice | Reason |
|---|---|
| The task gets no model: `Await => (s -> s)`, as Shpadoinkle `m (a -> a)` | The model stays unique while the task waits (11.3). Other events write it meanwhile. The write of the task goes to the model at its end |
| One task at a time | JSPI switches the wasm stack, not the shadow stack in linear memory. A second waiting task would put its frames below the first, and the first would return over them |
| `finish_task` is a second, sync call | Ops of the task are not lost when another call runs between the resume and the promise callback |
| Same reply table and block handle as other replies | A task of a removed block is dropped (`run_task` returns 0). A task in an item writes that item, also after a move |
| A `Ctx` field, not a new `Attr` variant | A field costs about 0.9 KB of app wasm (8.4). An `Attr` variant costs about 2.5 KB (11.4) |

Test: `shpadoinkle/examples/await.roc`, `shpadoinkle/tests/e2e/await_test.roc`: a task waits for `/slow` (2 s) while three clicks change the count, a second task (two waits, the second one posts the first body) starts only after the first task, the count stays after the first task writes, a task in an item writes that item after a reverse, `app.tasks()` is 0 at the end, render law 11 checks.

Break checks (each one reverted after the run):

| Break | Test that fails |
|---|---|
| `run_task` called without `WebAssembly.promising` | `await_test`: `Mismatch(Waiting, "0")` (the wait throws) |
| Tasks run at the same time | `await_test`: `Mismatch(ChainAfterSlow, "200 [...]")` |
| `finish_task` with the root env | `await_test`: `Mismatch(ItemWrite, "i1 i0")` |
| `on_click_await` keeps the model of the click and writes it at the end | `await_test`: `Mismatch(Done, "loading")` (the second task wrote back the old status) |

Open issues:

| Issue | Note |
|---|---|
| Only `fetch!` and `request!` wait. No timer, digest or file wait | One `Suspending` import for each kind, as the hosted functions of 7.1 |
| A task cannot read the model | Read it in the handler with `on_click_with` and `Ctx.spawn!`, and pass the value to the task |
| One task at a time | A shadow stack for each task would allow more. The host would set `__stack_pointer` before a wait and after it |
| Each app imports `env.js_await_http`, also when it uses no task | The runtime and `scripts/prerender.mjs` give it. Other hosts of the wasm must give it too |
| Not in `TestHost` | A task needs the browser |

## 12. Repository layout

| Path | Content | Status |
|---|---|---|
| `platform/` | Fork of Joy 0.34 (`UPSTREAM.md`). Roc modules in `platform/platform/` | Builds |
| `platform/host/host.zig` | Host ported from Rust to Zig 0.17 (section 13) | 443/443 platform checks pass |
| `platform/host/roc_platform_abi.zig` | ABI from `roc glue` with ZigGlue | Generated |
| `package/` | Shpadoinkle package: `Cont` (Stage 1), `Out`, `Lens`, `Ctx` (typed effects, 7.1), `Attr`, `Html` (with subscriptions, 7.2, `each_sel` and `on_at`, 11.4), `TestHost` (6.8), `Await` (experimental direct-style tasks, 11.8) | `roc test package/main.roc`: 109 pass |
| `package/TodoMvc.roc`, `package/CtxTyping.roc` | TodoMVC tests and the `Ctx` typing check. Imported by `package/main.roc`, not exposed | Pass |
| `apps/calculator/` | Tutorial calculator on the local platform and package | 5 checks pass |
| `experiments/blocks-sim/` | Block template simulation (section 6) | Runs, 2 expects pass. Superseded by `package/` |
| `experiments/platform-sketch/` | Stage 2 contract and `Ctx` (section 7) | Type-checks, no host |
| `experiments/signals-sim/` | Revision 1 slot simulation and the benchmarks in 5.1 | Runs, test passes. Superseded by `blocks-sim` |
| `hostlib/` | Host code shared by both hosts (8.3). Step 4 added `ROC_BYTES` (bytes Roc allocates, `alloc.zig:193`) | Zig unit tests pass |
| `shpadoinkle/platform/` | Block platform: `main.roc`, `Template.roc` (lowering to ops, 8.2), `Host.roc` (14 hosted functions, 7.1, and 2 experimental ones, 11.8), `release.roc` (made by `build.zig` from `main.roc`, 11.6) | `roc test`: 16 pass |
| `shpadoinkle/law/check/`, `shpadoinkle/law/release/` | The `law` package of the platform: `Html.render` for the render law check, or "" in a release build (`-Dshp-release`, 8.4) | |
| `shpadoinkle/host/` | Block host: `host.zig` (with the debug check, 11.6), `compile.zig` (template compiler, 8.2), `keyed.zig`, `ops.zig`, `roc_platform_abi.zig` (generated) | Builds into `shpadoinkle/platform/targets/wasm32/host.wasm` (check host) and `shpadoinkle/platform/targets/release/wasm32/host.wasm` (release host). `compile.zig` and `keyed.zig` have Zig tests |
| `shpadoinkle/www/` | `runtime.js` (also broken promises, hydration and tasks, 11.6 to 11.8), `index.html`, `serve.mjs` (dev server for the examples and `apps/*_shp`, with `/quote`, `/echo`, `/slow` and `POST /upload` for the effect tests; a page with `<!--ssr-->` gets the static render of its app, 11.7) | |
| `shpadoinkle/examples/` | `counter.roc`, `blocks.roc`, `todomvc/` (with the Joy TodoMVC browser tests), the effect examples `time.roc`, `debounce.roc`, `fetch.roc`, `keyboard.roc`, `ports.roc`, `navigation.roc`, `modal.roc`, `upload.roc`, `subs.roc` (subscription lifetimes), and the step 4 apps `copies.roc` (writes in place, also `on_click_at` and `each_sel` since 11.4) and `jsbench.roc` (js-framework-benchmark, `each_sel` since 11.4). `blocks.roc` has quiet writes (11.4). Step 5: `promises.roc` (breaks each promise of 6.7 on purpose, 11.6), `hydrate/` (11.7), `await.roc` (11.8) | 32/32 browser tests pass |
| `shpadoinkle/tests/e2e/` | Browser tests and their runner: `counter`, `calculator`, `blocks`, the step 3 tests (11.2), `copies`, `jsbench` (11.3), and `promises`, `hydrate`, `await` (step 5) | |
| `scripts/bench.sh`, `scripts/bench.mjs` | `zig build bench`: js-framework-benchmark operations on both hosts (8.4) | |
| `scripts/prerender.mjs` | Static render of an app at build time, with its wasm (`start`, `render_static`), for hydration (11.7) | Run by `zig build apps` |
| `apps/calculator_shp/` | The calculator on the block host, with a `Ctx` reply | Browser test passes |
| `package/core.roc` | Package header without `Cont`, for the block platform | |
| `build.zig` | Both hosts, apps and tests. `zig build e2e` runs the Joy suite, then the Shpadoinkle suite (`scripts/e2e-shp.sh`, port 8788). `zig build bench` uses the same ports. `-Dshp-release` builds the Shpadoinkle examples without the law check | `zig build test` and `zig build e2e` pass |

## 13. Zig host

The Rust host (`platform/host/rust-reference/host.rs`, kept for porting upstream fixes) is ported section by section to `platform/host/host.zig`. In step 2 its allocator, canary, Roc callbacks, buffers, interning and LIS moved to `hostlib/` (8.3), which the block host also uses.

| Topic | Rust host | Zig host |
|---|---|---|
| ABI file | Hand-written (`roc glue` overflowed its stack then) | Generated by `roc glue` with ZigGlue |
| Layout constants | `offset_of!` on hand-written types | `@offsetOf` with a field-type check (`fieldOff`, `hostlib/mem.zig:39`) |
| Payload field names | Some named by layout order | Named by source position, checked by type |
| Stack canary floor | `top - STACK_SIZE` | Also works when the linker puts the stack first, as the 2026-10-11 linker does (`hostlib/canary.zig:13`) |
| `host.wasm` size | 59,473 bytes | 32,203 bytes (32,681 after the `hostlib` split) |
| TodoMVC app size (`--opt=speed`) | 107,142 bytes | 87,936 bytes |

Verification: the Joy apps built against the Zig host pass all 443 platform harness checks with `-Dopt=speed`, `-Dopt=dev` and `-Dsmall-buffers`. The browser suite (`zig build e2e`, 28 Playwright tests in headless Chromium) passes with `-Dopt=speed`, `-Dopt=dev` and `-Dsmall-buffers`.
