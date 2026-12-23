# Boink with Signals: Technical Design

Status: plan steps 1 to 6, the review, shape writes, SVG parts, the deep capture check and concurrent tasks are done (history in section 11). Toolchain: Roc nightly `2026-11-18-a520eed` (developed on `2026-10-11-7d256b9`), Zig 0.17.0.

This document tells what the system is now. Each claim has a test or a measurement. Line references are `path:line` in the current tree.

## 1. Goal

Implement the [Shpadoinkle](https://shpadoinkle.org/concepts) UI model in Roc for the browser:

| Shpadoinkle idea | Requirement |
|---|---|
| The view is a pure function of one model | No component state. No `Msg` type |
| A handler is a continuation | A state transformer `s -> s`, also for async replies |
| Components compose through lenses | `liftC` |
| Backends are polymorphic | One view value. Static HTML, the browser and tests interpret it |

Add to this: updates as fine-grained as Solid and Svelte 5 (no view re-run, no tree diff), on our own platform with a Zig host.

## 2. Summary

| Decision | Choice |
|---|---|
| View | `view : Html(Model)`. A value, not a function: a template with holes that read the model |
| Hole | A function of the model, for example `text_of(\|m\| m.name)`. The host calls it again only when its scope is dirty |
| Handler | `on_click(\|s\| ...)` is `s -> s`. `on_click_with(\|s, ctx\| ...)` is `s, Ctx(s) => s` |
| Lens | `{ get, over }`, no `set`. Modify-shaped, so a write stays in place (4.8) |
| Composition | `focus(lens, html)`, `each(lens, key, html)`, `each_sel(...)`. They lift holes and handlers one time, when the view is built |
| Reactivity | Write tracking by scope. A handler in item k of an `each` dirties only item k and its ancestors. A quiet handler (`on_at`) dirties no list. A shape handler (`on_shape`) dirties no item it keeps |
| Backends | `Html.render(view, model)` (static), the wasm host (live), `TestHost` (pure), hydration of a static render |
| Host | Zig. Roc lowers the view to flat ops, Zig compiles them to templates. Keyed lists use LIS |
| Effects | Typed `Ctx(s)` methods on private hosted functions, one for each JS feature. Experimental direct-style tasks with JSPI |
| Subscriptions | Nodes in the view. They start and stop with their block |
| Checks | Render law after each update, broken-promise lines from a debug check host, HTML nesting check |
| Joy | The source of the host code in `hostlib/` ([licenses/joy](../licenses/joy/README.md)) |

## 3. Background

### 3.1 Joy and the Zig host

```
app.roc (pure)  --roc build --target=wasm32-->  app.wasm = host.wasm + app
   init / update / render / subscriptions          | exports: start, dispatch*, cmd_ptr, effects_ptr, js_alloc
                                                   v
                                     runtime.js (mount)  <-->  DOM / fetch / timers
```

| Layer | Joy | Location |
|---|---|---|
| App contract | `Model`, `Msg`, `init`, `update`, `render`, `subscriptions` | `platform/main.roc:2` |
| Render | Each update runs `render(model)`, builds a full tree, diffs it | `host/host.zig:1138` (`renderCurrent`) |
| Diff | Keyed children, LIS | `host/host.zig:895` (`diff`), `:965` (`diffChildren`) |
| Lazy | Skips a region when the thunk function and capture bytes are equal | `host/host.zig:590` (`lazySame`) |

The locations are those of the Zig 0.17 port of Joy's Rust host (Joy `0.34.0`) that this repo's history has up to `628ae29`. Joy apps passed 443/443 harness checks and 28/28 browser tests on it. Stack canary, Roc callbacks, word buffers, interning and LIS in `hostlib/` come from that host.

### 3.2 Stage 1: Boink as a library on Joy

The message type is a continuation, so no platform change is necessary: `Cont(a) := [Pure(a -> a), Io(...)]` (`Cont.roc:7`), `Cont.lift` (`:39`), `Cont.lift_html` (`:53`), in this repo's history up to `628ae29`, with a calculator app and 5 checks. This stage re-runs the view and diffs it on each update. The block platform replaces that (4.8).

## 4. Design

### 4.1 Idea and the render law

`Html(s)` is a description with holes. Its meaning is a function of the state:

```
render : Html(s), s -> Str          meaning of a view: one model in, one page out
```

| Law | Check |
|---|---|
| After any event sequence, the live DOM equals `render(view, model)` built from nothing | `TestHost` expects (`packages/core/TestHost.roc`, `tests/unit/TodoMvc.roc`), and in the browser after each update (6.6) |

A template is static structure plus holes. The host builds the static part one time and keeps one cell for each hole:

```
view value (Roc, built once)          host (Zig)                          DOM
El "li"                               block: template #3, env [5]
  Hole class |t| ...   -- hole 0 ---> cell: "open"        --ATTR-->       <li class="open">
  On "click"   |t| ... -- handler --> (block, handler)    <--click--
  TextOf       |t| ... -- hole 1 ---> cell: "todo 5"      --TEXT-->         todo 5
```

### 4.2 Types

All holes and handlers are lifted to the root model. Arguments: model, env (index path of the `each` items around the hole), depth (0 at the root), and event data for a handler.

```roc
Out.Text(s) : (s, List(U64), U64 -> Str)          # text, attribute hole of each kind; show flag ("" is false); switch key
Out.Keys(s) : (s, List(U64), U64 -> List(Str))    # each
Out.Fn(s) : (s, List(U64), U64, Str -> s)         # handler
Out.Reply(s) : (s, List(U64), U64 -> s)           # effect reply
Out.Pred(s) : (s, List(U64), U64, Str -> Bool)    # remove_if
Ctx.Act(s) : (s, List(U64), U64, Str, Ctx(s) => s)
Attr(s) := [Static(Str, Str), Hole(U8, Str, Out.Text(s)),     # kind 11 property, 12 live widget state, 13 flag, 14 style
	On(Str, U8, [Pure(Out.Fn(s)), With(Ctx.Act(s))]), RemoveIf(Str, Out.Pred(s)),
	OnList(Str, (Str, U64, List(s) -> List(s))), Select(Str)]
Html(s) := [Text(Str), TextOf(Out.Text(s)), El(Str, List(Attr(s)), List(Html(s))), Each(Out.Keys(s), Html(s)),
	EachSel(Out.Keys(s), Out.Text(s), Html(s)),
	Show(Out.Text(s), Html(s)), Switch(Out.Text(s), (Str -> Html(s))), Keyed(Str, Html(s)), Sub(Str, Str, Attr(s))]
Html.Sel(a) :: { item : a, sel : Str, key : a -> Str }      # opaque, made only by each_sel
Lens(s, a) := { get : s -> a, over : s, (a -> a) -> s }
```

| Module | Location |
|---|---|
| `Out` | `packages/core/Out.roc:11` |
| `Attr` | `packages/core/Attr.roc:6`, `Hole` `:12`, `On` `:22` |
| `Html`, `Html.Sel` | `packages/html/Html.roc:9`, `:38` |
| `Lens` | `packages/core/Lens.roc:3` |
| `Ctx` | `packages/core/Ctx.roc:10` |

| Choice | Reason |
|---|---|
| One plain function type for each kind, no `Box`, no `Out` tag union | `Box.unbox` of a function in Roc code pulls in the boxy runtime (about 105 KB to 120 KB). Only the host calls boxed functions (6.1) |
| Root model, not the part | Lifting composes `get` at build time. The host never sees lenses or part types |
| `Env` index path, not keys | `List.get` and `List.update` are O(1). The host updates the env when items move |
| Handler kinds are one `On(event, mode, Pure(f) or With(f))`. Hole kinds are one `Hole(kind, name, f)`. A boolean or `show` flag is a `Text` ("" is false), not a `Bool` function | Each `Attr` variant and each function type costs code in each lift instance and in each box worker (7.2) |
| Hole kinds named by role: 11 property (HTML attribute), 12 live widget state (HTML property: the value of an input, written only when it differs), 13 flag (boolean attribute), 14 style | The same four kinds serve a frontend that is not HTML (`packages/ui`, docs/gpu/DESIGN.md). Hole kinds, `Sub` kinds and event names are a contract between a frontend and its platform; core only carries them. `View.render` is the canonical print of a view's tree: HTML for `Html` views |
| `Attr` declared before `Html` | The compiler crashes when a nominal type refers to a later one that holds a boxed function (8, roc-lang/roc#12237) |

### 4.3 Lifting

A zoom is a lens plus how many env entries it uses (`step`: 0 for `focus`, 1 for `each`). Type `Zoom(s, a)`, `packages/html/Html.roc:388`.

| Part | Lifted form | Location |
|---|---|---|
| Read hole | `\|s, env, d\| f(get(s, env, d), env, d + step)` | `lift_text` `packages/html/Html.roc:485` |
| Handler | `\|s, env, d, ev\| over(s, env, d, \|a\| k(a, env, d + step, ev))` | `lift_fn` `:492` |
| Reply | Same as a handler | `lift_reply` `:495` |
| Handler with `Ctx` | `take!` the part, run, `put` it back. In an `each` the item stays in its place (`item_read`, `item_write`) in every `each`, so any lawful lens round-trips, also one that computes its list, and a handler that changes it copies the parts it writes (4.7, lens laws) | `lift_act_with`, `item_read`, `item_write` (`packages/core/Lift.roc`) |
| Tree | Map over nodes, one time | `lift` `:538`, `lift_attr` `:514` |
| `each` index write | `update_at` crashes on a stale index, so nothing keeps the old list for a fallback | `update_at` `:475` |

### 4.4 Combinators

| Combinator | Type | Boink |
|---|---|---|
| `text`, `el`, `class`, `attr` | static | `text`, `h` |
| `text_of`, `class_of`, `attr_of`, `prop_of`, `bool_of`, `style_of` | `(s -> X) -> ...` | a view that reads the model |
| `on_click`, `on_input`, `on_key`, ... | `(s -> s)`, `(Str, s -> s)`, ... | `onClick` |
| `on_click_with` | `(s, Ctx(s) => s)` | `onClickM` |
| `focus` | `Lens(s, a), Html(a) -> Html(s)` | `liftC` |
| `focus_try` | `Lens(s, Try(a, e)), Html(a) -> Html(s)` | `liftMC` |
| `each` | `Lens(s, List(a)), (a -> Str), Html(a) -> Html(s)` | keyed list |
| `each_sel` | `Lens(s, List(a)), (a -> Str), Lens(s, Str), Html(Html.Sel(a)) -> Html(s)`. The item reads `item()`, `selected()`, `map(f)` | keyed list with a selection (Solid `createSelector`) |
| `on_select(event)`, `on_click_select({})` | `Attr(Html.Sel(a))`: make this item the selected one. Quiet | |
| `on_at(lens, event, f)`, `on_input_at`, `on_click_at` | `Lens(s, a), Str, (Str, a -> a) -> Attr(s)`. A quiet handler: it writes only the part behind `lens`, which holds no list an `each` shows | |
| `on_shape(event, f)`, `on_click_shape` | `Str, (Str, s -> s) -> Attr(s)`. A shape handler: it can add, remove and move items, and write the model outside the items, but it changes no item that stays in a list | |
| `remove_if(event, p)`, `on_click_remove` | An item handler that deletes its own item. `each` lifts it to a list write | |
| `on_list(event, f)`, `on_click_list` | An item handler that writes the whole list. Refreshes all items. Not in an `each_sel` item | |
| `show`, `switch` | `(s -> Bool), Html(s)`, `(s -> Str), (Str -> Html(s))` | `eitherH`, routes |
| Subscriptions | `every`, `on_window`, `keyboard`, `on_key_down`, `on_port`, `on_port_with`, `on_scheme`, `on_reduced_motion`, `on_frame` (5.2) | |
| `on_file`, `on_file_with` | File input change: `FileInfo` (`id`, `name`, `size`, `mime`). JS keeps the `File` | |
| `on_click_await(task!)` | Experimental direct-style task (5.3) | |
| `transition`, `intro`, `outro` | `Anim -> Attr(s)`, aliases of `Anim.transition`, `Anim.intro`, `Anim.outro` (core, since D3 of docs/BOINK_SCHEMA.md): the static attribute `data-boink-t`, `data-boink-in`, `data-boink-out` with the spec (`Anim.css({})`, `.global()`). The `.boink` form is `transition:css`, `in:css\|global`, `out:css`. The block of the element plays an intro when a refresh mounts it and leaves (its nodes stay, frozen, until the outro ended) when it goes (docs/ANIMATION_DESIGN.md 4.2, 8.3). Kinds: `Anim.css({})` (the app's CSS), and the built-ins `Anim.fade`, `fly`, `slide`, `scale`, `blur` of an options record with defaults (`fade({})`, `fly({ y: 20 })`; `.boink`: `in:fade={{ duration: 200 }}`), which the host plays as keyframes, instant under reduced motion unless `.always()` (`.boink`: `in:fade\|always`) (8.5), and `Anim.custom({ duration, css: \|t, u\| style })`, your own keyframes sampled when the view is built (`.boink`: `in:custom={spin}`). An easing can be `linear(...)` with stops (8.5.7) | Svelte `transition:` |
| `animate` | `Anim -> Attr(s)`, alias of `Anim.animate` (core): the static attribute `data-boink-animate`. With `Anim.flip({ duration, delay, easing })` (defaults 400 ms, 0, cubic out; `.always()` plays under reduced motion) on the root element of a keyed `each` item, the items that the list inserts, removes or moves slide from their old places to their new ones, and a leaving item leaves the flow at its place (docs/ANIMATION_DESIGN.md 4.5, 8.6). The `.boink` form is `animate:flip`, `animate:flip\|always={{ duration: 200 }}`, only on the root element of a keyed `{#each}` item | Svelte `animate:flip` |
| `on_frame` and `Motion` | `on_frame : (F64, s -> s) -> View(s)`: kind `frame`; the handler runs once on each frame of the host while the node is mounted, with the frame time in ms. `core.Motion`: a tween (`Motion.tween({ duration, easing })`) or a spring (`Motion.spring({ stiffness, damping })`) held in the model: `to(x)`, `step(t)`, `moving()`, `value()`; deterministic in `t`. Mount the frame only while it moves: `show(\|m\| m.bar.moving(), on_frame(\|t, m\| { ..m, bar: m.bar.step(t) }))`, in a `scope("bar", ...)` so a frame calls only the holes that read `bar`. The `.boink` form is `{#if bar.moving()}<boink:frame on={bar = bar.step(event)} />{/if}` (docs/ANIMATION_DESIGN.md 3.4, 8.7) | Svelte `tweened`, `spring` |

Locations in `packages/html/Html.roc`: `el` `:61`, `text_of` `:73`, `on_list` `:146`, `on_at` `:156`, `on_input_at` `:160`, `on_click_at` `:164`, `on_shape` `:171`, `on_click_shape` `:175`, `on_select` `:180`, `on_click_select` `:183`, `focus` `:187`, `focus_keyed` `:191`, `each` `:195`, `each_sel` `:214`, `show` `:247`, `switch` `:252`, `focus_try` `:256`, `every` `:275`, `on_file` `:307`, `render` `:316`.

Example, shortened from `examples/todomvc_l3/app.roc`:

```roc
todo_item : Html(Todo)
todo_item = el("li", [class_of(|t| if t.done "done" else "open"), on_click(|t| { ..t, done: !t.done })], [text_of(|t| t.title)])

view : Html(Model)
view = el("div", [], [
	el("ul", [], [each(todos_lens, |t| t.id, todo_item)]),
	text_of(|m| "${m.todos.keep_if(|t| !t.done).len().to_str()} left"),
])
```

`Html.el("table", ...)` puts each run of rows in one `tbody`, as the HTML parser does (`table_rows` `packages/core/View.roc:300`, `is_row` `:317`). A row is a `tr`, or a slot (`each`, `each_sel`, `show`, `focus_keyed`, also nested) whose part is a `tr`.

### 4.5 Backends

| Backend | Interpretation of `Html(s)` | Location |
|---|---|---|
| Static | `render(view, model) : Str`. Calls every hole one time. Escapes text and attribute values. Leaves out an attribute with a `javascript:` URL (`View.refuses`), as `runtime.js` and the test host do (`refuses`; one table, `hostlib/test/urls.txt`). The native hosts load no page and keep it (`View.render_in`) | `packages/html/Html.roc:517` (`View.render`, `packages/core/View.roc:250`) |
| Live | Mount: clone templates, fill cells. Event: run the handler, refresh dirty scopes | `platforms/web/host/host.zig`, `platforms/web/www/runtime.js` (6) |
| Test | Pure. Mount to a tree, fire handlers by selector, compare with `render`, count hole calls and DOM writes. `write` applies a root write; `run_task!` and `run_task_in!` run a task with a scripted `Await` | `packages/core/TestHost.roc`: `write` `:188`, `run_task!` `:198`, `run_task_in!` `:206`, `mount` `:449` |
| Hydration | Static HTML from the build, then the live host adopts the nodes by template path | `platforms/web/www/runtime.js:917` (`hydrateFrom`), 6.5 |

### 4.6 Update rule

A handler runs in a block. Its env is the write origin. After the write:

| Scope | Refresh? | Reason |
|---|---|---|
| Ancestors of the origin (up to the root) | Yes | They can read the whole part that changed |
| The origin and its descendants | Yes | They read the changed part |
| Other items of the same `each` | No | An item reads only its own item. The types make this true |
| Items of another `each` (a sibling over the same list, with other keys or the same keys) | As for a write from outside its items | The origin is a list of steps. A step is an item of one `each`: its key and the handle of its block (index and generation). Only the `each` that holds that block has a hot item (SE1) |
| Sibling unkeyed `focus` scopes | Yes | Two lenses can overlap |
| Items of an `each` after a select write (`on_select`) | Only the item on the origin path. No keys call, no reconcile | A select handler writes only the selection, so no list an `each` shows (checked, 4.7). The quiet hint is gone (W7, C4c) |
| Kept items of an `each` after a shape write | Only the item on the origin path. The keys call and the reconcile run: new items mount, gone items go, kept items move | A shape handler changes no item that stays in a list (checked, 4.7) |
| Items of an `each_sel` with the old or the new selected key | Yes, fully | Their `selected()` changed. The selected key hole is called one time for each refresh of the slot |
| All items of an `each_with` that a write reaches (by its pair scope labels, else every write), an item write too | Yes, fully | The items read the shared state (`docs/BOINK_SHARED_STATE.md`). No hole call (C2) |
| A gated `each` (`Lift.each_eq`, `Dvui.each`) after a full write | None when the list is `==` to its old value: no keys call. Otherwise the keys call and the reconcile run, and a kept item refreshes only when it is not `==` to its old value (or it is on the origin path) | The host keeps the model from before the write and calls the gate (`Out.Diff`). Not in an item that moved in this refresh (its env changed); select and shape writes keep their rules. docs/gpu/improve-A-model.md 1.4. Gates are DVUI only (C3): the web hosts and the default desktop engine compile a gate as its child (an ungated scope, the same page) |
| A gated part (`Lift.focus_eq`, `Dvui.focus`) after a full write | Only when its part is not `==` to its old value | As for a gated `each` |

Refresh of a hole: call it, compare with the cell, write the DOM only when the value changed. Refresh of an `each`: call the keys hole, reconcile by key with LIS, mount new items, remove old items, then refresh the items the rule selects.

Handler mode (`Attr.On(event, mode, f)`): bit 1 "up" (the origin is the scope of the list around the item: `on_list`, `on_select`), bit 2 "quiet", bit 4 "shape". The hints `.quiet()` and `.keeps_items()` set bits 2 and 4 on any handler (`Attr.quiet`, `Attr.keeps_items`): `on_input(f).quiet()` is `on_input_at`, `on_click(f).keeps_items()` is `on_click_shape`. With gated lists they are needed only for very large lists. The handlers of one element for one event are quiet (shape) only when all are quiet (shape) with the same origin (`platforms/web/host/compile.zig:315`, `packages/core/TestHost.roc:663`). They run in order, then one refresh. The host keeps the kind of the write in `WRITE` (`platforms/web/host/host.zig:619`); `reconcile` skips a kept item of a shape write at `:720`.

| Write | Origin | Kind | Holes called: TodoMVC (100 todos) or jsbench (1,000 rows) |
|---|---|---|---|
| Root handler (`on_click`, toggle all) | root | full | 412 |
| `on_input_at(draft_lens, ...)` in new-todo | root | quiet | 11 |
| `on_shape("keydown", add_key)`: add one todo | root | shape | 16 (11 root holes, the keys hole, 4 holes of the new todo) |
| `on_click_shape(clear_completed)` | root | shape | 12 |
| Item handler | item | full | 16 |
| `on_click_list` | list scope | full | 3,001 |
| `on_click_select` in an `each_sel` item | list scope | quiet | 7 (selected key hole, 3 holes in the old row, 3 in the new) |
| jsbench `on_click_shape`: append 1,000 rows, swap rows | root | shape | 3,002 (was 6,002), 2 (was 3,002) |

How a root write that changes a list avoids a refresh of all items. Options:

| Option | Result |
|---|---|
| Mode bit "shape" (chosen): the handler states that it changes no kept item | The host already finds new, gone and moved keys in the reconcile, so it needs no more data from Roc. One bit in the existing op code, no new `Attr` variant, no glue change. Sound by default: a plain `on_click` stays a full write. The check host verifies the promise (4.7) |
| Item identity: skip an item that is the same Roc allocation as before | Not possible: the host does not see the item layout, records are inline in the list buffer, and a write in place keeps the address of a changed item |
| List operations that give the changed keys (`push`, `remove`, `set_at(key)`) | A key list back from Roc needs a new return type for each handler (glue change, a copy of each key). Added, removed and moved keys are already known from the reconcile. Only "set at key from the root" would gain, and an item handler already does that |
| Separate bits for "the shape changed" and "item contents changed" | That is the shape bit: "contents of kept items did not change". Full writes keep the old meaning |

### 4.7 Rules (promises) and their checks

| Rule | Reason | Enforcement |
|---|---|---|
| Handlers and replies do not capture the model or a part of it. An `{#await}` task holds the parts it binds at its start (its snapshot, docs/BOINK_TASK_WRITES.md D3), never the model box | A capture keeps the old part alive, so the next write to it copies (4.8) | The model comes as an argument. Check host: model capture check at any depth (6.7); for an await, the start check (6.7, TC2) |
| Lenses use `over` | `get` then `set` copies | The `Lens` type has no `set` |
| Lenses keep the lens laws (below) | Holes read what handlers wrote; an effectful item handler writes its item back through the lens | Documented (`packages/core/Lens.roc`). A gate that misses a change is reported by the check host (below) |
| A gated part's `==` sees every change its view shows | A gate skips an equal part. `==` says `0.0 == -0.0`, but `to_str` prints `"0"` and `"-0"` (F2), so such an item keeps its old text | Check host: `verify` after a refresh that skipped a part by its gate (`Why.gate`). Use the ungated `each`/`focus` (`Dvui.each_any`/`focus_any`) where signed zero shows |
| An item of an `each_sel` cannot change the selection | The host refreshes items by the selected key | Types: `Html.Sel` is opaque; `on_click_select` is a type error outside an `each_sel` item |
| An item reply writes only its item | Reply typing through `focus` and `each` | Types (`tests/unit/CtxTyping.roc`) |
| Keys of an `each` are unique among siblings | Reconcile matches by key | Check host: `dbgKeys` (`platforms/web/host/host.zig:1408`) |
| A select handler (`on_select`) writes no list an `each` shows, other than the items around it | A select refresh does not reconcile and skips the other items | Check host: `verify` after a select refresh (`Why.select`, `hostlib/engine/engine.zig`) |
| A shape handler (`on_shape`, `on_click_shape`) changes no item that stays in a list, other than the items around it | A shape refresh skips the kept items | Check host: `verify` after a refresh that skipped a kept item. The line names the item key (`Why.shape`, `host.zig:1381`, `:1513`) |
| The view is valid HTML nesting | The parser changes such a static render, so a server page does not hydrate | `Html.el` adds `tbody`. Check mode: nesting check (6.6) |

A broken promise is one line in `app.promises`, only in check mode, only in the check host. Examples:

| Promise | Line |
|---|---|
| Unique keys | `broken promise: each keys: key "k0" is at items 0 and 2. ...` |
| Select handler | `broken promise: select handler: the "click" handler (on_select) wrote a list that an each shows: the item count of an each changed from "2" to "3"` |
| Shape handler | `broken promise: shape handler: the "click" handler (on_shape or on_click_shape) changed the item "k1" that stays in an each: a hole changed from "k1" to "k1 changed"` |
| Capture | `broken promise: model capture: a reply (time) of the "click" handler holds a part of the model at depth 2 (path +80 > +48; refcount 2, 1 in the model), so the next write to it copies it. ...` |
| Nesting | `broken promise: html nesting: at div > div > p, the view has <div>, the HTML parser gives nothing. ...` |

`examples/promises_l3/app.roc` breaks each promise on purpose; its specs (`examples/promises_l3/specs/`, the step `expect-promise`, BOINK_SPECS 6.16) want the exact line for each, and none after a correct update (`expect-law`). Capture buttons (`waiting`, `promises.roc:54`): `item`, `nested`, `string` and `task` hold a deep part (one line each); `copy` (a new string built from an item) and `constant` (a top-level constant) give no line; rows 0 and 1 share a string inside the model. `Browser.law!` (`tests/e2e/Browser.roc:29`) and `TodoPage.close!` fail on any line, so every browser test of a correct app checks that no promise is broken.

**Lens laws.** `focus`, `each` and their gates rely on them; nothing checks them at run time.

| Law | Statement | Needed by |
|---|---|---|
| get-over | `lens.read(lens.modify(s, f)) == f(lens.read(s))` | every hole reads what a handler wrote |
| over-identity | `lens.modify(s, \|a\| a) == s` | a scope that writes nothing changes nothing; an effectful item handler (a task starter) writes its item back unchanged |
| over-over | `lens.modify(lens.modify(s, f), g) == lens.modify(s, \|a\| g(f(a)))` | replies and task writes compose |
| in place | `over` passes `f` a part that is unique when `s` is (never get-then-set) | performance only (4.8) |
| filtered lenses | get-over holds for writes that keep the filter true of kept items; an item that stops matching leaves the view (intended) | a filtered `each` |

An effectful (`With`) item handler, and so a task start, reads its item at its index and writes it back there (`Lift.item_read`, `item_write`) in every `each`, `each_sel` and `each_with`. The list keeps its length and order through the lens, so any lawful lens round-trips, also one that computes its list (a filter, a sort): no other item of the stored list changes or moves. The item is shared with the list while the handler runs, so its write copies the parts it writes: a field costs nothing (the item is copied into its slot), an append to a list inside the item copies that list, one allocation of its size for each write (measured: +1 allocation and +12 KB at 1,000 inner `U64`s in one write, RL2). A plain handler, a reply and a task write are in place. Take and put of the item (`item_take`, `item_put`: the item left the list while the handler ran, so an append was in place) reordered or lost the hidden items of a computed list, with no message and no failing law (F1, docs/gpu/improve-A-model.md 4.1; RL2, docs/BOINK_CONSOLIDATE.md), and no setter can undo it: the item must leave the list to be unique. `each_computed` is `each` without the stored mark (edit reports and removals are not indexes of the list the model stores).

### 4.8 Why blocks, not a virtual DOM

Revision 1 kept Joy's model (re-run the view, diff, skip clean lens slots). Revision 2 replaced it:

| Problem with re-run and diff | Block design |
|---|---|
| Each update allocates a full tree and diffs it | The view is a value. Holes re-run, the tree does not |
| `liftC` (`Html.map`) walks the subtree on each render and stops `lazy` from skipping | Lifting happens one time, at build |
| `lazy` compares closure capture bytes | No `lazy`. A clean scope is not visited |
| A get/set lens copies the model on each write | Lenses carry `over` |
| `subscriptions : Model -> List(Sub)` is a second view, diffed after each update | Subscriptions are view nodes with the lifetime of their block |

Roc writes in place when the refcount is 1. 20,000 writes to a 100,000-element list, `--opt=speed`:

| Case | File (`experiments/signals-sim/bench/`) | Time |
|---|---|---|
| Unbox, update, rebox | `unique.roc` | 0.00 s |
| Old model kept alive | `shared.roc` | 1.91 s |
| Handler captures the rendered model | `capture.roc` | 1.87 s |
| Get/set lens: `set(h(get(m)), m)` | `lens_getset.roc` | 1.79 s |
| Modify lens: `over(m, h)` | `lens_over.roc` | 0.00 s |
| Three modify lenses composed | `lens_nested.roc` | 0.00 s |

## 5. Effects, subscriptions and tasks

### 5.1 Effects

| Topic | Design |
|---|---|
| Handler | `on_click_with(\|s, ctx\| ...)`: reads the state, starts effects, returns the new state |
| Reply | Each `Ctx` method takes a reply `X -> (s -> s)` with a fixed `X`. The host applies it to the state at reply time |
| Type safety | Hosted functions are in `platforms/web/Host.roc`, which the platform does not expose. Only `Ctx(s)` calls them. A wrong reply type is a type error |
| `Ctx(s)` | A record of three primitives (`packages/core/Ctx.roc`): `send!(Reply(effect, reply))` for all effects with a reply and `send!(Task(task))` for a direct-style task (5.3; `Io` tasks of `ctx.run!` and `ctx.latest!` are such tasks, docs/gpu/DESIGN.md 4.7), `say!(kind, a, b)` for the effects without a reply, and `access!(env, mode, reply)`, the reads and writes of `Io` tasks (the block platform's crashes: it does not run `Io` tasks yet). `Ctx.Effect` (`:25`) names the effect, `Ctx.Payload` (`:36`) is the one reply record of all effects. The methods (`get!`, `now!`, ...) are package functions over these fields. The platform fills the record (`ctx_for`, `platforms/web/main.roc:73`); the package cannot import the platform. `Ctx.zoom` lifts the replies and tasks of `send!` and the `access!` of tasks with the zoom of the handler. `say!` needs no lift
| Reply target | The reply carries the handle of the handler's scope block (item, `focus_keyed` scope or root; `scopeOf`, `host.zig:1146`), not of a `show` or `switch` part. The host finds the current env at reply time, so a moved item still gets its reply |
| Removed block | The reply is dropped and freed (`stat_dropped`) |
| Reply call | Each hosted function with a reply gets the same `Box(({ model, env, status, headers, body, time, value } -> Box(Model)))` (`platforms/web/Host.roc:14`). The platform makes it at one place (`main.roc:77`). The host fills the fields of the effect (`replyArg`, `host.zig:1296`) and calls it (`applyReply`, `host.zig:1302`) |

```
handler: ctx.after!(ms, reply)                                 packages/core/Ctx.roc
  -> (ctx.send!)(Timer("", ms), reply')                        ctx_for, platforms/web/main.roc
  -> Host.timer!(block, ..., one reply box)                    main.roc
  -> roc_timer: keep (block, reply, kind) under an id, queue   platforms/web/host/host.zig
runtime.js runEffects: setTimeout(...)                         platforms/web/www/runtime.js
  -> reply_time(id, now)                                       host.zig
  -> takeReply: block live? env of the block                   host.zig:1185
  -> applyReply: call the boxed reply, model consumed          host.zig:1302
  -> refresh from the root (4.6)
```

| `Ctx` method | Reply | Hosted function | Effect code |
|---|---|---|---|
| `after!(ms)`, `now!` | `s -> s`, `I64` | `timer!` (key "") | 3 |
| `debounce!(key, ms)`, `cancel!(key)` | `s -> s` | `timer!` (with a key), `cancel!` | 3, 4 |
| `digest!`, `digest_file!` | `List(U8)` (empty on failure) | `digest!`, `digest_file!` | 5, 6 |
| `current_url!` | `Str` | `url!` | 7 |
| `log!` | none | same name | 8 |
| `port_send!` | none | `port!` | 12 |
| `show_modal!`, `close_modal!` | none | same names | 13, 14 |
| `spawn!(task!)` (experimental, 5.3) | the task's write | `task!` (the waits: `wait!`) | 15 |

A method with a reply calls `send!` with an `Effect` tag (`Timer`, or `Call(kind, num, text, bytes)`, one host operation of the `Io.call!` table, docs/gpu/DESIGN.md 5.3: `digest!` kind 16, `digest_file!` 81, `current_url!` 6; step C0 of M11, 2026-11-28). HTTP is not a `Ctx` effect: apps send it with `Http` in `Io` tasks, kind 1. A method without a reply calls `say!` with a kind: 1 `cancel!`, 2 `log!`, 3 `navigate!`, 4 `push_url!`, 5 `replace_url!`, 6 `port_send!`, 7 `show_modal!`, 8 `close_modal!` (`ctx_for`, `main.roc:87`). The app API is the same as before.

| Choice | Reason |
|---|---|
| One `send!` with an `Effect` tag and one reply record for all effects, not one field and one reply type for each effect | Each `Ctx` field is one more closure in each `Ctx.zoom` instance, and each reply type is one more box shape with its own worker code. Sum over 22 apps: about -120 KB (7.2) |
| HTTP headers cross as `"name\tvalue"` lines; the host splits them into the Roc list (`headerList`, `host.zig:1214`), only when the reply is live | A Roc split was 6 KB to 13 KB of app wasm in each app with HTTP (`fetch`, `upload`). The host part is about 0.4 KB, one time |
| Effect queue fields are inline (length, words) | JS reads them before the next call |
| `debounce!` is a keyed timer in JS. A new timer with the same key drops the old reply (`drop_reply`) | The old reply holds a closure; the host must free it |
| A modal view also sets `open` with `bool_of` | `showModal` adds `open`. Without it in the model, the render law fails |
| A `details` needs no such rule | The render law does not compare a `details`' `open`: the user toggles it with the summary (a click, Enter or Space). The view may still write `open` with `bool_of`; the law does not check that the DOM keeps it. Its `toggle` event does not reach the app on Blitz (docs/RECIPES.md, recipe 5) |
| A modal view follows the `close` event (`on("close", ...)` sets `open` to false) | Escape and a `<form method="dialog">` close the dialog in the browser. Each close sends one `close` event, an open sends none |

Not ported from Joy: random, local storage, focus effects, file ranges (`request_file`), the timeout of a file upload.

### 5.2 Subscriptions

A subscription is a view node `Sub(kind, arg, handler)`. The handler is an `On` (`Pure` or `With`), so it can use a `Ctx` and lifts like a handler. It is not a DOM node.

| Combinator | Source in `runtime.js` (`startSub`, `:535`) | Event data |
|---|---|---|
| `every(ms, ...)` | `setInterval` | the time |
| `on_window(event, ...)` | `window` listener | key name of a key event, else "" |
| `keyboard(event, keys, prevent, ...)`, `on_key_down` | `document` listener, key filter and `preventDefault` in JS | `KeyEvent` |
| `on_port(name, ...)`, `on_port_with` | `app.sendPort(name, value)` | the value |
| `on_scheme(...)`, `on_reduced_motion(...)` (kind `media`, docs/COLOR_SCHEME_DESIGN.md) | `matchMedia` `change` listeners. The first value after the update that mounts the node (the `mounted` queue); a value only when it differs from the last one sent | `Light`/`Dark`; `Bool` (reduce) |
| `on_frame(...)` (kind `frame`, docs/ANIMATION_DESIGN.md 8.7) | `requestAnimationFrame`, asked again after each frame while the node is mounted; the stop cancels the pending frame | the rAF time stamp in ms, `F64` |

| Lifetime | Location |
|---|---|
| `mountBlock` writes a `SUB` op for each sub of the template | `platforms/web/host/host.zig:432`, op at `:459` |
| `freeBlock`, the one place where a block dies, writes `UNSUB` (`show` hide, `switch` change, item removal, nested blocks) | `:240`, op at `:243` |
| A source fires `fire(block, index, data)`; the host runs it like a handler, with the `Ctx` and env of its block | `:759`, `runAct` `:763` |
| A late fire for a freed block is dropped (handle generation) | `liveBlock` `:1177` |

### 5.3 Direct-style tasks with JSPI (experimental)

```roc
el("button", [on_click_await(|aw| {
	aw.sleep!(400)                                       # waits in place
	aw.sleep!(100)
	|s| { ..s, nap: "woke at count ${s.count.to_str()}" }  # the write, applied at the end
})], [text("nap")])
```

```
click -> on_click_await handler (sync): ctx.spawn!(task) -> roc_task: effect TASK id
runEffects -> runTask(id): WebAssembly.promising(run_task)(id)      TOP := stack pointer
  run_task -> task(aw) -> aw.sleep! -> Host.wait! -> roc_wait
    waitBegin: copy [sp, TOP) to the heap, stack pointer := TOP
    js_wait (Suspending) ... the wasm stack of the task waits
      other events, replies, subscriptions and other tasks run on the stack below TOP
    JS: result via js_alloc, [ptr, len] into the heap record of the wait, status
    waitEnd: (a task trapped and is not aborted yet: stack pointer := TOP)
             stack pointer = TOP? (else trap), copy the bytes back to [sp, TOP)
  task gives |s| ... -> kept under id
then finish_task(id) -> the reply with the model and env of that time -> refresh from the root
```

| Part | Location |
|---|---|
| `Await`: one primitive `wait!(kind, number, a, b, c)`; methods `sleep!`, `digest!`, `digest_file!`, `now!`, `current_url!`, `port_call!`; `scripted` (for tests) | `packages/core/Await.roc:20`; `scripted` `:33`, `sleep!` `:48`, `digest!` `:70`, `digest_file!` `:74`, `now!` `:78`, `current_url!` `:82`, `port_call!` `:88` |
| `Ctx.spawn!(task!)`, `task! : Await => (s -> s)`; `send!(Task(..))` | `packages/core/Ctx.roc:130`, `:21` |
| `Html.on_click_await` | `packages/html/Html.roc:122` |
| Platform: `Host.task!` with a box that runs the task; `Host.wait!` | `platforms/web/main.roc:97`, `await_for` `:101`; `platforms/web/Host.roc:51`, `:55` |
| Host: `roc_task`, `roc_wait`, `run_task`, `runTask`, `finish_task`, `task_abort` | `platforms/web/host/host.zig:1038`, `:1046`, `:1063`, `:1070`, `:1113`, `:1090` |
| Host: the stack of a waiting task: `TASK_TOP`, `getSP`, `setSP`, `waitBegin`, `waitEnd`; exports `task_waiting`, `task_saved` | `platforms/web/host/host.zig:977`, `:985`, `:995`, `:1007`, `:1024`; `:1105`, `:1108` |
| Canary write after a trap | `hostlib/canary.zig:27` (`repair`) |
| Runtime: `imports` (the `WebAssembly.Suspending` wait `js_wait`), `runTask`, `wait`, `app.onPortCall`, `app.waiting()`, `app.saved()`, `app.taskErrors` | `platforms/web/www/runtime.js:139`, `:773`, `:800`, `:1025`, `:1021` |

Without JSPI (RD1a). The wasm of every app with tasks imports `js_wait`; the wasm of an app without tasks does not.

| App | Without JSPI |
|---|---|
| With tasks (imports `js_wait`) | Does not start. `mount` rejects with `boink: this app uses tasks, which need JSPI (WebAssembly.Suspending); this browser does not have it`; `onFatal`, if the page gave one, gets that error once. Not a trap: no restart. No instance, no first view: the root stays as the page has it, so a server-rendered page stays readable |
| No tasks | Starts, as with JSPI |

Waits. All go through the one import `js_wait(kind, num, a, b, c, out)`: one hosted function, one import, one glue type.

| `Await` method | Kind | Result | JS |
|---|---|---|---|
| `op!(1, 0, method, url, body)` (HTTP of an `Await` task; apps send with `Http` in `Io` tasks) | 1 | status (0: no response) and body | `fetch` |
| `sleep!(ms)` | 2 | none | `setTimeout` |
| `digest!(alg, bytes)` | 3 | hash, no bytes on failure | `crypto.subtle.digest` |
| `digest_file!(alg, file)` | 4 | hash of the picked file, no bytes on failure | `crypto.subtle.digest` of the `File` |
| `now!` | 5 | `I64` ms since the Unix epoch | `Date.now()` |
| `current_url!` | 6 | path, query and fragment | `location` |
| `port_call!(name, value)` | 7 | `Try(Str, [NoReply])` | `app.onPortCall(name, f)`; `f` gives a string or a promise. No handler or a rejected promise: `NoReply` |

Many tasks can wait at the same time. JSPI keeps the wasm stack of a waiting task (wasm locals and frames), but not the shadow stack in linear memory, where Roc and Zig keep the values whose address they take (`__stack_pointer`, global 0 of the app, not exported). Options:

| Option | Result |
|---|---|
| One task at a time (before) | Sound, but a slow request blocks each task after it |
| A stack for each task on the heap; switch `__stack_pointer` at each wait | No copy. But each task has a fixed size, and an overflow writes into the heap below it: the canary check runs only at an allocation, so a deep call with no allocation corrupts memory before a trap. JS cannot set the global safely: between the promise and the resume of the wasm, other microtasks can call wasm |
| Copy the used part of the stack out at a wait and back at the resume (chosen) | Each task runs on the one stack, below TOP, with all of its 1 MiB. An overflow is an overflow of the normal stack: the canary check traps, and below address 0 the stack-first layout traps (memory access out of bounds). A waiting task is on the heap, so an overflow in one task cannot change another. The copy is in wasm, before and after the import call: no other code can run between. Cost: one copy of the depth of the task for each wait (the 300-level task of `tasks.roc`: about 80 KB) |

| Choice | Reason |
|---|---|
| The task gets no model: `Await => (s -> s)`, as Boink `m (a -> a)` | The model stays unique while the task waits. The write goes to the model at the end |
| The stack bytes go back to the same addresses | Frames hold pointers to other frames |
| TOP is the stack pointer at the entry of `run_task`, which has no frame (all work is in `runTask`, not inline) | Each JS call into wasm starts at the same stack pointer (no import calls back into wasm), so all tasks share TOP. `waitEnd` traps when the stack pointer is not TOP at the resume |
| `waitBegin` and `waitEnd` are `inline`, and `getSP` and `setSP` are inline asm with a memory clobber | The stack pointer set before the import must not be set back by a function epilogue. No memory access moves across them |
| The result of a wait goes to a heap record, not to the stack | JS writes it while the task waits, when other calls use the stack |
| JS reads the arguments of a wait before its first `await` | They can be on the stack of the task |
| `task_abort(id)` after a trap in a task | It sets the stack pointer back to TOP (no frame of its own), writes the canary again and drops the task. The allocations of the task stay (a leak). `app.taskErrors` keeps the error |
| `run_task` and `waitEnd` give the stack back first when TASK_TOP is set (`idleStack`, TW1) | JS calls `task_abort` in a later promise job. Until then TASK_TOP is still set and the stack pointer is the trapped task's, below TOP. A task that resumes in between (two tasks woken by one update, the first traps) failed the check in `waitEnd`, and a task that started in between ran below TOP and left the stack pointer there, so every older waiting task trapped at its resume. Tasks do not nest (the one import that runs JS under a running task's frames is `js_io`, which starts no task; `js_wait` runs after `waitBegin`; a resume runs from the job queue), so TASK_TOP set there means a trap, and it is the idle stack pointer. The check host traps with "a task started inside an Io call of a running task" if a task ever starts under `js_io` (`IN_IO`). Specs: `tests/spec/specs/task_trap.scm`, `task_trap_window.scm` |
| `finish_task` is a second, sync call | Ops of the task are not lost when another call runs between the resume and the promise callback |
| Same reply table and block handle as other replies | A task of a removed block is dropped. A task in an item writes that item, also after a move |
| A `Ctx` field, not a new `Attr` variant | A field costs about 0.9 KB of app wasm, an `Attr` variant about 2.5 KB |
| One primitive for all waits | One hosted function and one import. The `Await` methods are Roc functions on it, so an app pays only for the methods it uses |

Tests:

| Test | Checks |
|---|---|
| `tests/e2e/tasks_l3_test.roc` on `examples/tasks_l3/app.roc` | Two tasks wait at the same time (a 700 ms sleep, a 300 ms request), each after 300 or 200 levels of recursion with a frame read again after the waits ("301/301"); events while they wait; B ends first. 40 tasks at once (`many!`): all frames good, no stack bytes kept after. Row tasks: rows move and one goes while they wait; the writes go to the right rows, the task of the gone row is dropped. Stack overflow in a task while another waits: `RuntimeError: unreachable` (canary check), canary good, the app runs on, the other task ends with good frames. Each wait of the table above |
| `tests/e2e/await_test.roc` | The chain task ends while the slow task still waits |
| `tests/native/task_logic.roc` (`zig build e2e-native`) | A task in `TestHost` with `Await.scripted` (no browser): a root task, a task with no script, and an item task with each new wait through `TestHost.run_task_in!` |

`TestHost.run_task!` (`packages/core/TestHost.roc:135`) runs a root task. `TestHost.run_task_in!(h, lens, task!, aw)` (`:143`) runs a task of a nested block (a `focus` part or an `each` item) through the lens to its part. `TestHost` cannot take the task that a handler starts: the `Ctx` functions give `{}`, and Roc has no mutable cell, so a task cannot come back out of `ctx.spawn!`. So the test names the task and the lens. `run_task_in!` refreshes all scopes (as `write`); the host refreshes only the path of the block. `roc test` cannot run a task: an `expect` cannot call an effectful function.

## 6. Platform and host

### 6.1 Contract and entry points

```roc
platform ""
	requires {
		[Model : model] for init! : Str, Ctx(Model) => Model,
		view : Html(Model)
	}
```

`platforms/web/main.roc:1`. Apps and the platform get `Html`, `Ctx` and the other types from `packages/core/main.roc`.

| Symbol | Roc type | Location (`main.roc`) |
|---|---|---|
| `roc_init` | `Str => Box(Model)`. Calls `init!` with the `Ctx` of the root block (handle 0) | `:65` |
| `roc_view` | `{} -> Template(Model)`. The lowered view (6.2) | `:108` |
| `roc_render` | `Box(Model) -> Str`. `Html.render` for the render law, through the `law` package. "" in a release build | `:112` |
| `roc_drop_str`, `roc_drop_keys`, `roc_drop_model`, `roc_drop_hole` | Droppers. `roc_drop_hole` only makes glue emit `Template.Call` | `:129` (`drop_hole_for_host`) |
| 14 hosted functions (5.1) and 2 experimental ones (5.3) | One for each JS feature; one `wait!` for all waits of a task | `platforms/web/Host.roc` (`call!`, `task!`, `wait!`) |

Boxed functions in the ops take one record and consume it: `Template.Call(s) : { model : Box(s), env : List(U64), ev : Str, block : Template.Block }` (`packages/core/Template.roc:17`).

| Function | Type | Host call (`platforms/web/host/host.zig`) |
|---|---|---|
| Hole, `show` flag, `switch` key | `Box((Call(s) -> Str))`. A flag gives "" for false | `callText` `:322`, `callFlag` `:331` |
| `each` keys | `Box((Call(s) -> List(Str)))` | `callKeys` `:338` |
| Handler, subscription | `Box((Call(s) => Box(s)))`. Only a `With` handler builds a `Ctx` (`act_box`, `Template.roc:135`) | `runAct` `:763` |
| `switch` branch | `Box((Str -> Template(s)))` | `branchTemplate` `:146` |

All go through `callErased` (`host.zig:279`): the boxed function is borrowed, the argument consumed. After a change to these types, regenerate the glue: `ulimit -s unlimited; tools/roc/roc glue <roc-src>/src/glue/src/ZigGlue.roc boink/host platforms/web/main.roc`. The host derives the op layout from the entry point types, so a mismatch fails at compile time. Check the hashed record names (`__AnonStruct_...`) after a regeneration.

Two builds of the host (`build.zig:64`): the check host (`debug = true`, `platforms/web/targets/wasm32/host.wasm`) with the debug check and the live heap count, and the release host (`platforms/web/targets/release/wasm32/host.wasm`). The release platform `platforms/web/release.roc` is made from `main.roc` (`releasePlatform`, `build.zig:193`): release host, `platforms/web/law/release/` (no static render), no `debug_on`, `debug_report`, `heap_live` exports. `scripts/roc-build-app.sh` selects it with `--replace-dep` (`zig build apps -Dboink-release`). The browser tests need the check build.

### 6.2 Template lowering (Roc) and compiler (Zig)

`Template.lower` (`packages/core/Template.roc:34`) walks the view one time and gives a flat list of ops in pre-order, `Template.Op` (`:31`): `{ code, n, a, b, text, keys, act, branch }`. Unused fields hold a shared stub. The walk is a loop with a stack of nodes to do (`lower_node`, `:59`), not a recursion: LLVM inlines the first level of a recursive function into its caller, so a recursive walk had two copies (TodoMVC -15.7 KB, 7.2). Each op is made by one function, `op_with` (`:53`), not by a record update of a stub op. The handler box is one function for both kinds (`act_box`, `:134`): it matches `Pure` or `With` inside the box.

| Code | Op | Fields |
|---|---|---|
| 1 | Element | `a` tag, `n` children. Its attribute ops follow, then its children |
| 2, 3 | Static text, text hole | `a`; `text` |
| 4, 5, 7 | `each`, `show`, `focus_keyed`. One child node follows | `keys`; `text` (flag); `a` key |
| 9 | `each_sel`. One child node follows | `keys`, `text` (selected key) |
| 6 | `switch` | `text` (key), `branch` |
| 8 | Subscription | `a` kind, `b` argument, `act` |
| 10 to 14 | Static attribute, attribute, property, boolean, style hole | `a` name, `b` value; `text` |
| 20 to 27 | Handler; mode = code minus 20 (bits 1 up, 2 quiet, 4 shape): 21 `on_list`, 22 `on_at`, 23 `on_select`, 24 `on_shape` | `a` event, `act` |

`platforms/web/host/compile.zig` (`compile`, `:124`) builds the templates in host memory:

| Field | Content |
|---|---|
| `html` | HTML of the fragment, static parts escaped as in `Html.render` (`escape`, `:341`) |
| `refs` | Node paths of the nodes the host addresses (`refOf`, `:171`) |
| `holes` | `{ kind, ref, name, f }`. Kind 0 text, 1 attribute, 2 property, 3 boolean, 4 style property |
| `handlers` | `{ ref, event, off, len, mode }`: all handlers of one element for one event |
| `slots` | `{ kind, ref, text, keys, child, key, branch }` at an anchor comment. Kind 0 `each`, 1 `show`, 2 `switch`, 3 `focus_keyed`, 4 `each_sel` |
| `subs` | `{ kind, arg, act }` |
| `first`, `last`, `lead` | The DOM range of a block |

| Choice | Reason |
|---|---|
| Lowering in Roc, compiling in Zig | A Roc template compiler was most of the base app size. Roc only makes the boxes |
| A text hole is a comment `<!---->`. The first write puts a text node in its place | Adjacent text would parse as one text node |
| Adjacent static texts are one node. A template without nodes gets one comment | Paths match the DOM. A block always has a range |
| Style holes go last, one for each property; the host joins them (`writeStyle`, `host.zig:380`) | Same string as the static backend, without a Roc join |
| A handler gives the new model. No fallback to the old model | A fallback keeps the model alive during the call, so the write copies |
| A `switch` branch is lowered when the host asks for its key; one template for each key is cached (`host.zig:144`) | The branch is a function of the key |

### 6.3 Host (Zig)

```
start                -> roc_view -> ops -> compile.zig -> templates -> mount root block
dispatch(block, handler, data), fire(block, sub, data), reply_*(id, payload)
  -> call the boxed act or reply ({ model, env, ev, block }) = model'   in place, model stays unique
  -> refresh from the root (4.6)                                       hole calls, cell compares
  -> ops                                                               TEMPLATE, CLONE, TEXT, ATTR, PROP, BOOL, ON, MOVE, REMOVE, SUB, UNSUB, INTRO, LEAVE, REVIVE, FLIP
boink_left(block)    -> the outro of a leaving block ended: REMOVE, free (docs/ANIMATION_DESIGN.md 4.2)
                        (false after REVIVE: a refresh brought the leaving block back, 4.4)
FLIP(anchor)         -> before an each with `animate` inserts, removes or moves items (4.5, 8.6)
runtime.js applies ops by node handle; check mode: render law, promises, nesting; then the effect queue
```

| Part | Location (`platforms/web/host/host.zig` unless named) |
|---|---|
| Template table, `switch` cache | `TMPLS` `:109`, `SWITCH` `:144` |
| Blocks: template, parent, item index, key, node handle base, cells, slot children. Handle = 20-bit index + 12-bit generation. A slot whose generation wraps is not used again | `Block` `:174`, `GEN_SHIFT` `:191`, `freeBlock` `:240` |
| Mount | `mountBlock` `:432`, `mountSlot` `:482` |
| Refresh (4.6): hot item, keyed sibling skip | `refreshBlock` `:553`, `refreshSlot` `:564` |
| Keyed reconcile: plan (match by key, LIS), remove, mount, move, refresh. Quiet: no keys call. Shape: kept items off the origin path stay. Selection fan-out with a copy of the old key for each reconcile | `Write` `:619`, `reconcile` `:650`, `selChanged` `:627`, `inFan` `:641`, `platforms/web/host/keyed.zig:43` (`plan`) |
| Handler: env, origin (list scope for mode "up"), acts in order, `stat_write`, refresh | `dispatch` `:754`, `runAct` `:763`, `scopeOf` `:1146`, `listScope` `:1153`, `refreshAll` `:1162` |
| Tasks (5.3): stack of a waiting task, waits, trap | `waitBegin` `:1007`, `waitEnd` `:1024`, `roc_wait` `:1046`, `run_task` `:1063`, `task_abort` `:1090` |
| Effects and replies | `roc_http` `:884`, `liveBlock` `:1177`, `takeReply` `:1185`, `reply_http` `:1244`, `headerList` `:1214`, `replyArg` `:1296` (one reply record for all effects, `ReplyArg` `:39`), `applyReply` `:1302`, `drop_reply` `:1311` |
| Debug check (check host, `if (DEBUG)`) | `dbgKeys` `:1408`, `verify` `:1457`, `stale` `:1425`, `verifySlot` `:1484`, `dbgReply` `:1565`, `PtrMap` `:1614`, `dbgCapture` `:1679`, `dbgDeep` `:1724`, `tellCapture` `:1840`, `heapLive` `:1888` |
| Ops | `platforms/web/host/ops.zig` |
| Shared code: allocator, spans, `roc_*` callbacks, `js_alloc`, canary, word buffers, interning, LIS | `hostlib/` |

| Stat export | Meaning |
|---|---|
| `stat_calls`, `stat_ops` | Hole calls and ops of the last update |
| `stat_write` | Bytes Roc allocated in the last handler or reply (`ROC_BYTES`, `roc_alloc` in `hostlib/alloc.zig`). The copy check of `copies_test` |
| `stat_dropped` | Replies dropped because the block is gone |
| `live_blocks`, `heap_used`, `dealloc_miss` | Leak and allocator checks |
| `heap_live` (check host only) | Bytes of the spans in use (`LIVE_BYTES`, `hostlib/alloc.zig:213`). Counted only when `track_live` is set (`build.zig:24`), which is the check host only |

### 6.4 Runtime (`platforms/web/www/runtime.js`)

| Part | Location |
|---|---|
| `build(html, ns)`: a fragment from the template HTML by DOM calls (tags, quoted attributes, the four escapes, empty comments). `ns` is the namespace of the top elements; `svg` and `math` start their namespace | `:93` |
| `childNs(parent)`: the namespace of a child of `parent`. SVG in SVG, MathML in MathML, HTML in the HTML integration points (`HTML_IN`: `foreignObject`, `desc`, `title`, `mi`, `mo`, `mn`, `ms`, `mtext`) and in HTML | `:82`, `HTML_IN` `:79` |
| `fragOf(t, ns)`: the fragment of template `t` for namespace `ns`, built at the first clone in that namespace. CLONE takes `ns` from the parent of its `before` node (the slot parent), hydration from the parent of the adopted nodes | `:392`, CLONE `:285` |
| `imports`: the `env` imports, with the `WebAssembly.Suspending` wait `js_wait` | `:139` |
| `mount({ wasm, root, flags, check, hydrate })` | `:152` |
| `run`: apply ops. Events fired while ops are applied are dropped (`painting`); a MOVE gives the focus and text selection back | `:252` |
| `hydrateFrom`, `adoptBlock` | `:445`, `:471` |
| `startSub`, `readEffects`, `runEffects`, `runTask`, `wait` | `:535`, `:589`, `:690`, `:773`, `:800` |
| `onEvent`: one listener for each event type on the root, capture phase. Nearest element first, then ancestors. An event that does not bubble runs only on its target | `:870` |
| `checkPromises`, `firstDiff`, `checkNesting`, `checkLaw` | `:930`, `:956`, `:974`, `:988` |

| Choice | Reason |
|---|---|
| Node address is an integer handle into a JS array. A block of template T takes `refs` handles | Pre-order indexes change when lists change |
| Templates by DOM calls, not `<template>.innerHTML` | The HTML parser changes some markup (`tr` gets a `tbody`, a `div` closes a `p`). DOM calls give exactly the paths of the view |
| Block DOM range from `first` (or the lead slot) to `last`. Children of a slot go before its anchor | MOVE and REMOVE of a block are one range op |
| Property hole sets the property and the attribute. On an SVG or MathML element, only the attribute (PROP `:324`) | The DOM stays equal to the static render. SVG properties such as `className` and `width` are read-only objects: a write throws in a module |
| Namespace from the parent element at clone time, not from the host | A slot part does not know its parent element in Roc or in `compile.zig`. The runtime has the parent node at each CLONE. No change to the ops, the host or the wasm size |
| One fragment for each namespace of a template | A `switch` branch or an item template can go in an HTML and an SVG parent. Most templates have one (HTML) |
| Cell values are host-owned byte copies | No Roc lifetimes in the host |

### 6.5 Hydration

The page holds the static render of the model. The runtime adopts those nodes instead of cloning templates. The host does not change.

```
build:   app.wasm --start, render_static--> build/<opt>/<app>.html      scripts/prerender.mjs (build.zig:211)
serve:   www/index.html <!--ssr--> := <app>.html                         platforms/web/www/serve.mjs:229
browser: mount({ hydrate: true })
  start -> ops; pass SCAN: make templates, keep CLONEs and TEXT values, no DOM
  adoptBlock(root block, root.firstChild): walk the template next to the server DOM
  pass ADOPTED: as usual, but CLONE does nothing
  no match: clear the root, pass APPLY (clone as usual); app.hydration.error names the template path
```

| Template node | Server DOM | Adoption |
|---|---|---|
| Element | The same tag (the template fragment has the namespace of the parent, so `linearGradient` keeps its case) | Kept, then its children |
| Static text | Text that starts with it (the parser joined it with a hole next to it) | `splitText` at the template length |
| Text hole | Text that starts with the hole value (from the TEXT op) | `splitText` at the value length. An empty value gets a comment |
| Slot anchor | The children of the slot; for a list, `show`, `switch` or `await`, between its region markers (`<!--boink:each-->` ... `<!--/boink:each-->`, `View.region`) | Adopt the child blocks in order; the close marker is the anchor (another slot: add a new anchor comment) |

What differs is repaired, not the whole page: a foreign node goes, a mismatched element is rebuilt, a missing one created, the adopted elements get the view's attributes, and the form controls the user changed before the boot keep their state and are delivered (docs/RECIPES.md recipe 3, "Hydration"; rows RD1b, HY1, JF3). Limits: the same model on the server and in the browser (same `init!` and flags; effects of `init!` do not run at build). A release build has no static render. A text value with `\r` or a leading newline in `<pre>` or `<textarea>` parses to other text, which the first update repairs.

### 6.6 Render law and nesting check

With `check: true` (on in the example pages, off with `?nocheck`), after each update `runtime.js` calls `render_static`, builds it with `build`, and compares a canonical form of both DOMs (comments dropped, adjacent texts joined, attributes sorted, `svg:` and `math:` before SVG and MathML tags, `canon` `:1914`). Result: `app.law`. The law checks the host against the view, not against the HTML parser.

The nesting check parses the same static render with the HTML parser in the context of the root element (`createContextualFragment`). When the two differ, `firstDiff` finds the first place and one line goes to `app.promises`, one time for each place. A `div` in a `p` works in the browser (the live DOM is the view), but hydration repairs its server page where the parser moved the nodes.

### 6.7 Model capture check

The host holds the one reference to the model box. In check mode, after `start` and after each `refreshAll`, the check host looks for a part of the model at any depth that something outside the model also holds (`dbgCapture`, `platforms/web/host/host.zig:1679`). That part is shared, so the next write to it copies it.

| Step | Work | Location (`host.zig`) |
|---|---|---|
| Pointer | A word is a pointer when, with its two low bits cleared (seamless slice `alloc \| 1`, tagged pointer), it is the data start of a sealed span | `heapSpan` `:1576`, `pointerOf` `:1586` |
| Holders | Only when a reply or task waits that was not told: walk each span its closure reaches, and keep the reply id for each span | `dbgDeep` `:1724`, `PtrMap` `:1614` |
| Model graph | Walk from the model box, breadth first. For each span: the references from the model, the lowest pointer to it (its data start), the first parent and the offset of the pointer | `Part` `:1718` |
| Compare | The first span in walk order that a reply reaches and that has a refcount larger than its references in the model. One line with the holder, the depth and the path | `dbgDeep` `:1773`, `sayPath` `:1797` |
| Top check | The spans the model box points to: refcount against the references in the model. It also finds a holder that is not a reply ("something outside the model holds a part of the model") | `dbgCapture` `:1679`, `tellCapture` `:1840` |
| Await start (TC2) | An await's replies (the task its start made, the task's children and their writes; `REPLY_AWAIT`, set in `dbgReply` while `startAwait` runs or a task of an await runs) hold the parts the task bound at its start (D3) by design: each field path that it reads, as the reads of `run` (EFFECT_DESIGN 6), so `row.url` holds the url, not all of `row`. The deep walk and the top check pass over them. Their start is checked instead: the box the start gives back must have the refcount it had before the start. One more reference is a capture of the model box (the settle or the task holds the call record `c` with `c.model`), told at the start | `dbgStartBegin`, `dbgStartEnd` |
| Task node start (EF4d) | A task node (a `<boink:effect run>`, a load) is a subscription of kind "task". Its task holds what it read at its start: the reads of `run` (EFFECT_DESIGN 6) or the key of the load, during the whole request. Its start (`runAct` with a subscription of kind "task") is checked as an await's start, and its replies are an await's replies. A handler's task is checked as before, also when the handler has the name "task" (it is not a subscription) | `runAct`, `dbgStartBegin`, `dbgStartEnd` |
| Derive tables (`{@render e}`, `View.computed`) | The table of a derive of the child form (op 16, `n` 0) holds its key and its view from data by design: the key of `{@render card(title, items)}` is `(title, items)`, and `Html.text(title)` holds `title` (docs/RENDER_VALUE_DESIGN.md D7). The switch entries compiled for the child keep a table too (an earlier one, for a later table of the same shape). Before the top check tells a part, it counts the references to it in the spans that these tables reach (the walk stops at the parts of the model) and tells only a refcount past the model's references and these. A walk past `DEEP_BUDGET` counts fewer, so the check tells (no line is lost) | `derivesHold`; engine `valueTables` |

Line: `broken promise: model capture: a reply (time) of the "click" handler holds a part of the model at depth 2 (path +80 > +48; refcount 2, 1 in the model), so the next write to it copies it. ...`. The line of the await start (TC2): `broken promise: model capture: a reply (task) of the "init" handler holds the model box (refcount 2, 1 before the start of its await), so the next write copies the model. The start of an await must not capture the model: its task binds the names it reads`. For a task node the line says "task" in place of "await". Depth 1 is a part the model box points to. The path gives the byte offset of each pointer: from the model box data, then from the data start of each part. Roc puts record fields in its layout order (alignment, then name). An offset in a list is the item index times the item size. In `examples/promises_l3/app.roc`, `+80 > +48` is the `name` of `rows` item 2 (a `Row` is 24 bytes).

| Choice | Reason |
|---|---|
| Refcounts after the update, not allocated bytes per write | It finds the holder before the copy happens |
| Conservative: each word that looks like a pointer counts | An extra count can only hide a capture. Stale words in list capacity and integers that look like pointers add counts |
| A span gets a line only when a reply reaches it and its refcount is larger than its references in the model | Two conditions. A wrong pointer in a reply makes no line for a part that is unique or shared only inside the model (rows 0 and 1 of `promises.roc` share a name) |
| The deep walk runs only while a reply or task waits that was not told | Nothing else holds a part after an update. Most updates of most apps have no waiting reply, so no walk |
| One line for each reply | A told reply is not in the next walks. A capture of another reply is still found |
| Free spans are not sealed in the check host (`hostlib/alloc.zig:140`, only with `track_live`) | A stale pointer to free memory is not walked. The release host does not change |
| A walk larger than `DEEP_BUDGET` (8,388,608 words, `:1721`) gives no line | An incomplete count can make a false line |
| A path of offsets, not field names | The host does not know the layout of the model |
| An await's task is checked at its start, not by the parts it holds (TC2) | A task binds the names it reads at its start (D3): a name that is a heap string or list is a part of the model that the waiting task holds, and the deep check cannot tell that binding from a capture. The model box can: the start gets the box in its call record and gives it back, so its refcount after the start is the one before, unless a closure the start made holds the box. This catches TC1's captures (`boink_aw` and core `await_box` reading `c.block` in the settle) at the start, before any write, also while an `Io` task runs |
| Known gap: a task of an await or a task node that captures the model record (not its box) | `\|m\| \|io\| greet!(m.name, io)` captures all of `m`, inline: to the host that is a task that binds every field. A plain view should bind the names its task reads first, as boink does. Templates had the gap too: before EF4c, the task of `<boink:effect run>` read the model in place and captured the whole record. boink now reads each field path of `run` into a local before the task (`boink_r1 = $boink_m.feed.url`), and the task of `{#await}` binds its reads with the same rule (`boink_r1 = boink_m.feed.url`). The check host does not see this capture, so the unit tests "effect tasks (EF4c)" and "await reads (AWH)" of `zig/boink/src/gen.zig` are its only guard |
| Constant data is not checked | A top-level constant is static data: refcount 0, not in a span. The first write to it copies it one time, with or without a capture; after that the copy is unique. So a capture of it costs no more copies. The `constant` button of `promises.roc` checks that it gives no line |

A string literal inside a function body (for example in `init!`) is on the heap with a refcount in this nightly, so a capture of it is a real capture and gets a line. Only top-level constants are static.

Limits: the deep walk finds only a reply or a task as the holder (8). A walk costs O(model heap + reply closures) for each update while a reply waits (7.4).

## 7. Measured numbers

### 7.1 Cost per update

TodoMVC with 100 todos. Holes from the test backend (`tests/unit/TodoMvc.roc` expects) and from the browser (`examples/todomvc_l3/`, `?n=100`, headless Chromium, `--opt=speed`, `stats.ms`: host and DOM work without the law check). Browser rows were measured after the selection and quiet-write stage (11), the add and clear completed rows after the shape stage (`zig-out/shape/todo_measure.mjs`, a local script, not in the tree).

| Event | Holes (test) | DOM writes (test) | Holes (browser) | DOM ops (browser) | Time (ms) |
|---|---|---|---|---|---|
| Mount | 412 | 830 | 412 | 616 | 6.9 |
| Toggle one item | 16 | 5 | 16 | 5 | 0.9 |
| Type in an item's edit field | 17 | 1 | 17 | 1 | 0.1 |
| Delete one item | 12 | 2 | 12 | 2 | 0.2 |
| Type in the new-todo field (`on_input_at`) | 11 | 1 | 11 | 1 | 0.2 |
| Click the current filter (`on_click_at`) | 11 | 0 | | | |
| Add one item (`on_shape`) | 16 | 10 | 16 | 8 | 0.1 |
| Clear completed (`on_click_shape`; 3 done in the test, 4 in the browser) | 12 | 4 | 12 | 5 | 0.2 |
| Change the filter (`switch` mounts the new branch) | 508 | 795 | 508 | 698 | 2.8 |
| Toggle all (root handler) | 412 | 204 | 412 | 200 | 0.5 |

Test and browser counts differ where the browser test starts from another state (99 or 100 todos) and where the browser groups writes into ops.

Shape writes, before and after. TodoMVC rows: browser, the same script on both builds; the add runs 21 times, so the list grows to 121 todos. jsbench rows: `zig build bench` (7.3) before and after:

| Event | Holes before | Holes after | DOM ops | ms before | ms after |
|---|---|---|---|---|---|
| Add one item (TodoMVC, 100 to 121 todos) | 412 to 496 (4 for each todo, plus 12) | 16 | 8 | 0.2 | 0.1 |
| Clear completed (TodoMVC, 120 todos) | 480 | 12 | 5 | 0.3 | 0.2 |
| Append 1,000 rows (jsbench, 1,000 rows) | 6,002 | 3,002 | | 5.9 | 5.5 |
| Swap rows (jsbench, 1,000 rows) | 3,002 | 2 | 2 | 0.7 | 0.3 |

| Operation (Joy vdom against block host) | Joy | Block host |
|---|---|---|
| Toggle one item of n | Build n-row tree, diff n rows | Holes of that item plus ancestors |
| Add an item at the root | Full view and diff | With `on_shape`: one keys call, O(n) key compare in the host, the root holes and the holes of the new item, one block clone |
| Allocation per update | The whole tree | Changed strings only |

### 7.2 Sizes

Bytes, measured 2026-10-12 (`scripts/roc-build-app.sh`). "check" is the default build (check host, static render for the law). "release" is `-Dboink-release` (release host, no static render). "Before" is commit `c25d713`, "now" is the working tree.

| App | speed, check | speed, release | size, check | size, release | Joy speed / size |
|---|---|---|---|---|---|
| counter, before | 114,232 | 80,781 | 98,625 | 71,073 | 26,760 / 23,429 |
| counter, now | 110,291 | 78,717 | 97,286 | 70,867 | |
| TodoMVC, before | 224,518 | 181,945 | 181,920 | 148,016 | 86,814 / 81,360 |
| TodoMVC, now | 194,822 | 156,934 | 162,604 | 132,011 | |
| jsbench, before | 165,055 | 127,255 | 142,688 | 112,030 | 86,198 / 78,393 (`jsbench_keyed`) |
| jsbench, now | 154,011 | 118,557 | 131,054 | 102,425 | |
| fetch, before | 166,229 | 138,229 | 140,519 | 117,038 | |
| fetch, now | 157,836 | 128,465 | 136,647 | 111,908 | |
| tasks, before | 222,060 | 190,810 | 182,486 | 156,811 | |
| tasks, now | 213,901 | 185,875 | 177,884 | 153,672 | |
| stress, before | 471,045 | 426,223 | 362,609 | 326,818 | |
| stress, now | 400,164 | 357,046 | 317,663 | 282,708 | |

All 22 block apps, speed release, before and now. Sum: 3,606,448 to 3,309,944 (-296,504). Each app is smaller:

| App | Before | Now | Delta | App | Before | Now | Delta |
|---|---|---|---|---|---|---|---|
| await | 125,077 | 117,328 | -7,749 | review | 500,499 | 478,680 | -21,819 |
| blocks | 193,298 | 172,658 | -20,640 | subs | 135,172 | 118,165 | -17,007 |
| copies | 182,475 | 166,565 | -15,910 | tables | 113,490 | 106,349 | -7,141 |
| debounce | 86,890 | 84,279 | -2,611 | time | 119,035 | 109,410 | -9,625 |
| keyboard | 100,680 | 98,224 | -2,456 | upload | 123,645 | 118,371 | -5,274 |
| modal | 83,134 | 81,958 | -1,176 | hydrate | 181,777 | 151,729 | -30,048 |
| navigation | 132,723 | 130,094 | -2,629 | svg | 154,378 | 130,565 | -23,813 |
| ports | 85,322 | 82,863 | -2,459 | counter | 80,781 | 78,717 | -2,064 |
| promises | 143,610 | 137,112 | -6,498 | TodoMVC | 181,945 | 156,934 | -25,011 |
| fetch | 138,229 | 128,465 | -9,764 | jsbench | 127,255 | 118,557 | -8,698 |
| tasks | 190,810 | 185,875 | -4,935 | stress | 426,223 | 357,046 | -69,177 |

| Host object | Before | Now |
|---|---|---|
| Block host, check | 78,027 | 78,467 |
| Block host, release | 57,612 | 58,040 (+428: `headerList`, `replyArg`) |
| Joy host | 32,917 | 32,917 |

#### Breakdown by origin

TodoMVC, `--opt=speed`. Sections from the release file. Origins from a debug build of the same source (`--debug --keep-temp`, the name section and the objects of the build); a debug build has a little more code than the release build. Script: `zig-out/sz/dbgb.sh` (local, not in the tree).

| Part | Joy | Block, before | Block, now |
|---|---|---|---|
| File | 86,814 | 181,945 | 156,934 |
| Code section | 72,002 | 152,291 | 130,276 |
| Data section (most of it is the boxy layout sidecar) | 13,872 | 28,553 | 25,565 |
| Debug build: Roc code of the app and the package (LLVM) | 24,883 (with `roc_update`) | 87,853 | 64,513 |
| Debug build: Roc builtins (Zig) with the boxy runtime | 24,815 | 28,226 | 29,013 |
| of which `roc_boxy_init_embedded` | 10,769 | 10,769 | 10,769 |
| Debug build: host code (block host or Joy host) | 13,982 | 19,981 | 20,127 |
| Debug build: hostlib and Zig std | 4,829 | 10,066 | 10,264 |
| Raw `roc_boxy_sidecar_blob` (in the object, before the link) | 23,364 | | 38,196 |

| App | Roc code, before | Roc code, now | Builtins, now | Data, now |
|---|---|---|---|---|
| counter | 18,685 | 16,123 | 18,309 | 10,328 |
| jsbench | 44,735 | 31,411 | 25,199 | 25,411 |

The TodoMVC target of Joy (86.8 KB) is not reached. The gap is now 70 KB: Roc code +39.6 KB (lift closures for each zoom, box workers for each kind, the lowering), data +11.7 KB (more layouts in the sidecar), host +11.6 KB (template compiler, keyed reconcile, tasks), builtins +4.2 KB. The boxy runtime is in Joy too, so it is not the gap.

#### Changes in the working tree

Each row is one change, in order, speed release:

| Change | TodoMVC | counter | jsbench | Other apps |
|---|---|---|---|---|
| Template lowering is a loop with a stack, not a recursion (`Template.roc:59`) | -15,688 | +2,068 | -2,843 | |
| `AttrOf`, `PropOf`, `BoolOf`, `StyleOf` are one `Hole(kind, name, f)`; `Out.Flag` is removed, a flag is a `Text` (`Attr.roc:12`) | -6,129 | -2,004 | -1,662 | |
| `On` and `OnWith` are one `On(event, mode, [Pure, With])` (`Attr.roc:22`) | -688 | -1,091 | -1,150 | |
| `Ctx` is `send!(Effect, reply)` and `send_task!`, not one field for each effect (`Ctx.roc:10`) | -371 | -293 | -500 | after rows 1 to 4: stress 426,223 to 378,359, tasks 190,810 to 189,263 |
| One handler box for both kinds, `act_box` (`Template.roc:134`) | -92 | -428 | -466 | |
| Ops made by `op_with`, no record update of a stub op (`Template.roc:53`) | -643 | -501 | -668 | |
| One reply record for all effects (`Host.roc:14`); `say!` for the effects without a reply | -1,718 | -133 | -1,726 | sum of 22 apps -118.6 KB; fetch +8,024 |
| HTTP headers split in the host, only for a live reply (`headerList`, `host.zig:1214`) | +318 | +318 | +317 | fetch -11,954; upload -5.7 KB |
| Sum | -25,011 | -2,064 | -8,698 | 22 apps -296,504 |

Rejected after measurement (reverted):

| Try | Result |
|---|---|
| Iterative `lift` (as the lowering) | TodoMVC +6.5 KB |
| Root view through a branch box | TodoMVC -3.6 KB, counter +10 KB; with the iterative lowering, worse than the lowering alone |
| Closures that capture only the fields they need (`lift_text` and others) | TodoMVC +1.7 KB |
| Same for `lift_act_with` | sum of 22 apps +20.8 KB, stress +11 KB |
| One box site for `Spec` and `Opt` | TodoMVC +8 KB |
| One list of boxes for each kind in the template (glue change) | TodoMVC +0.8 KB |
| Four boxes for each template and an index | TodoMVC +1.5 KB, counter +2.1 KB |
| One op for each step, with work items | TodoMVC +1.8 KB, counter +2.9 KB |
| `Each` and `EachSel` as one variant | -0.4 KB, +0.45 KB, 0 (noise) |
| A `Task` variant in `Ctx.Effect` in place of `send_task!` | tasks +8 KB. (A separate `Ctx.Send` union `[Reply(effect, reply), Task(task)]` around `Effect` is what core uses now: every app -0.35 to -0.57 KB at `--opt=size`; at `--opt=speed` 0 except the `Await` users, await +3.4 KB, promises +1.1 KB; docs/gpu/DESIGN.md, implementation notes, phase 3 follow-up) |
| HTTP headers split in Roc, in the reply worker of the platform | debounce +11 KB (apps without HTTP pay) |
| HTTP headers split in Roc, in `http_try` | fetch +9 KB |
| Post-link `wasm-opt -Oz` (binaryen) | TodoMVC 159,069 to 151,731 (-4.6 %). Not wired into the build; an optional step |
| Better packing of the data segments | about -0.6 KB |
| Remove the boxy runtime after the link (estimate) | TodoMVC about -13 KB code and -19 KB data. Not done: the linker cannot export the boxy symbols, and the host calls boxed functions by the layout data. Needs a compiler change |

#### Size factors and gotchas

Found in steps 4 to 6 (history, 11) and in this work. One row for each factor. Costs are app wasm bytes unless named.

| Factor | Measured cost | How to avoid it | Where |
|---|---|---|---|
| `Box.unbox` of a function (or of a value that holds a function) in Roc code links the boxy call path | 105 KB to 120 KB (TodoMVC 455,887 to 259,220 with the next rows of step 4) | Roc only boxes functions. The host calls them (`callErased`) | `Template.roc:122`, `host.zig:279` |
| Any `Box.box` of a closure links the boxy registration and a layout sidecar | `roc_boxy_init_embedded` 10.8 KB, `roc_boxy_register_erased_proc` 1 KB, hash map and arena about 2.5 KB; sidecar 38 KB raw, about 20 KB in the data section (TodoMVC). Joy pays the same base | No app-level fix. Fewer layouts make the sidecar smaller (8) | each `Box.box` in `Template.roc`, `main.roc` |
| A template compiler in Roc | counter 131,517 to 100,843, TodoMVC 218,603 to 209,660 | Roc lowers to flat ops; Zig compiles them | `Template.roc:34`, `compile.zig` |
| `Html.render` (static render for the render law) in the app | TodoMVC 209,660 to 178,973 without it | Release build: the `law` package is replaced by `platforms/web/law/release/` | `main.roc:112`, `scripts/roc-build-app.sh` |
| Each `Attr` variant: one more arm in each `lift_attr` instance and in the lowering | about 2.5 KB each (step 4); 4 hole variants to 1: TodoMVC -6.1 KB | One variant with a kind field (`Hole`, `On` with a mode and `Pure` or `With`) | `Attr.roc:6` |
| Each function type (`Out.Flag` next to `Out.Text`): one more lift, box and host call path | part of the -6.1 KB above | A flag is a `Text`, "" is false (`flag_fn`) | `Html.roc:457` |
| A general `at(lens, attr)`: a new `lift_attr` instance with `Ctx.zoom` for each part type | TodoMVC 222,199 to 212,844 | Specific forms: `on_at(lens, event, f)` | `Html.roc:156` |
| Each `Ctx` field: one more closure in each `Ctx.zoom` instance | about 0.9 KB each (step 4); 14 fields to 3: TodoMVC -0.4 KB, jsbench -0.5 KB | One `send!` with an `Effect` tag, one `say!` | `Ctx.roc:10`, `:146` |
| One reply type for each effect: each type is one box shape with its own worker | sum of 22 apps -118.6 KB when merged | One reply record (`Ctx.Payload`) for all effects | `Host.roc:14`, `main.roc:77` |
| A feature in a shared worker is paid by each app | header split in the reply worker: debounce +11 KB | Put it in the host, or in the path of the feature only | `host.zig:1214` |
| String parsing in Roc (`Str.split` and others) | header split: fetch +13.5 KB, upload +6.2 KB | The host builds the Roc list (0.4 KB host code, one time) | `host.zig:1214` |
| A recursive function called from outside: LLVM inlines its first level into the caller, so the body is there two times | lowering: TodoMVC 15.7 KB, jsbench 2.8 KB | A loop with a stack. Measure: an iterative `lift` was +6.5 KB | `Template.roc:59` |
| Lambda-set dispatch is inlined at each call site | `Html.render` with one call site for each kind: TodoMVC 226,244 to 206,844; the `Out` tag union matched at each call: 259,220 to 247,869 | One call site for each kind of function | `holes_of` `Html.roc:580`, `act_box` `Template.roc:134` |
| Style join in Roc | TodoMVC 244,859 to 226,244 | The host joins the style holes | `writeStyle` `host.zig:380` |
| The `With` arm of `lift` (`lift_act_with`: `Ctx.zoom`, `take!`, `put`) in each zoom instance | TodoMVC 2.1 KB, jsbench 5.3 KB, stress 50 KB | Open (8). Use a `Ctx` handler at the root or in few part types | `Html.roc:500` |
| A record update of a large record (`{ ..stub, code }`) copies the record at each site | `op_with`: TodoMVC -0.6 KB | One function that builds the record from its fields | `Template.roc:53` |
| A closure that captures only some fields of a record is larger than one that captures the record | TodoMVC +1.7 KB; `lift_act_with` sum +20.8 KB | Capture the whole `Zoom` record | `Html.roc:484` |
| `on_list` in an `each_sel` item: the list of `Html.Sel` values is wrapped and unwrapped | jsbench 155,094 to 153,017 without it | Use the selection | `Html.roc:214` |
| `std.HashMap` in the host needs `__multi3`, which the wasm link does not have | link error | A small hash table of its own | `keyed.zig:67` |
| The debug check, the capture check and the live heap count in the host | check host object 78,467, release 58,040 | Check host only (`if (DEBUG)`) | `build.zig:24`, `host.zig` |
| A debug build has other code than the release build | some KB | Use a debug build only for the names; measure the release file | |
| Post-link `wasm-opt -Oz` | -4.6 % (TodoMVC -7.3 KB) | Optional; not in the build | |

### 7.3 Benchmark

js-framework-benchmark operations, `zig build bench` (`scripts/bench.sh`, `scripts/bench.mjs`): `reference/joy/tests/apps/jsbench_keyed.roc` (Joy) and `examples/jsbench_l3/app.roc` (block host), same labels, seed, ids and DOM. Headless Chromium, `--opt=speed`, `?nocheck`, median of 10 runs (5 for 10k rows), 2 warmup runs. "script" is the click: host and DOM writes. "total" adds forced style and layout. Time in ms.

Run of 2026-10-12 on the working tree after the size work (7.2). "before" is the block script of the run on `c25d713`:

| Operation | Joy script | Block script | Block script before | Joy total | Block total |
|---|---|---|---|---|---|
| create 1k rows | 5.5 | 5.4 | 5.1 | 23.5 | 24.0 |
| replace all 1k rows | 8.0 | 7.1 | 7.8 | 24.1 | 26.5 |
| update every 10th row | 0.6 | 0.7 | 0.7 | 17.0 | 18.7 |
| select row | 0.4 | 0.1 | 0.1 | 17.2 | 0.2 |
| swap rows (`on_click_shape`) | 0.8 | 0.2 | 0.3 | 17.8 | 18.3 |
| remove row | 0.7 | 0.2 | 0.3 | 17.1 | 18.6 |
| create 10k rows | 52.9 | 48.4 | 50.7 | 246.6 | 250.5 |
| append 1k rows (`on_click_shape`) | 5.8 | 5.7 | 5.5 | 38.7 | 41.3 |
| clear 1k rows | 3.4 | 3.3 | 1.2 | 3.5 | 3.4 |

| Finding | Note |
|---|---|
| The size work (7.2) did not make the block host slower | Each "script" change is in the noise. "clear 1k rows" moved from 1.2 to 3.3 ms, and Joy moved from 1.4 to 3.4 ms in the same run, so the change is from the machine |
| Compare "script" | "total" is mostly style and layout, and it is noisy (about 0.5 ms on "script", more on "total") |
| "select row" is `on_click_select` in an `each_sel` | 7 hole calls, 2 DOM writes (`jsbench_l3_test` checks the counts) |
| Block host "script" is equal within noise or less for each operation | Larger gains: "select row", "remove row", "swap rows" |
| "swap rows" and "append 1k rows" are shape writes | 2 and 3,002 hole calls, not 3,002 and 6,002 (`jsbench_l3_test` checks the counts). Swap: 0.7 to 0.3 ms. Append: the 1,000 new rows (clone and 3 holes each) are most of the cost, so the gain (0.4 ms) is near the noise |
| In the shape writes run, "replace all" (6.2 to 7.8) and "create 10k" (48.3 to 50.7) changed with no change to their code path | Noise between runs. A second run of the same tree gave: replace all 6.5, create 10k 56.3, swap 0.1, append 5.7. The total columns show more noise ("select row" total 18.4 to 0.2) |

### 7.4 Copies

Cost of the deep capture check (6.7): `stress_l3_test` 13.0 s before, 12.8 s and 12.7 s after (the whole test with its compile; no change in the noise). The walk runs in `stress` and `copies` (checked with a temporary host that told each walk). No app gets a capture line.

`examples/copies_l3/app.roc` has lists of 50,000 numbers (400 KB). `tests/e2e/copies_test.roc` wants `stat_write` below 4 KB after a root handler, a `focus` handler, an item handler, an item reply, `on_click_at`, an `Html.Sel` item write and a select. What made copies before, and is gone: the old list kept for a fallback in the `each` zoom, `_ => a` in a handler fallback, a `Ctx` handler that read the part and then wrote it with `over`, a `take!` that gave a tuple (a destructured tuple keeps its fields shared), and field access in `sel_map` (`packages/html/Html.roc:435`). An item handler with a `Ctx` (in an `each`, an `each_sel` and an `each_computed`) reads its item in the list, so that lists computed by the lens round-trip (4.7, F1, RL2), and such a handler copies the one list of the item it writes, 400 KB: the test wants exactly that one copy there, and a plain item handler there in place.

## 8. Risks and open issues

| Risk or issue | Mitigation or note |
|---|---|
| Compiler crash: a nominal type that refers to a later nominal type with a boxed function inside | Declare the inner type first. [roc-lang/roc#12237](https://github.com/roc-lang/roc/issues/12237) |
| Value restriction: a generic constant is a compile error | Make it a function of `{}` |
| Roc ABI changes between nightlies | Regenerate glue (6.1). The host checks layouts at compile time |
| Boxy runtime: `Box.unbox` of a function in Roc code adds about 105 KB to 120 KB | Roc only makes boxed functions; the host calls them. Check the size after a change to `Template.roc` or `main.roc` |
| Lambda-set dispatch is inlined at each call site; LLVM inlining is not stable | One call site for each kind (`holes_of`, `packages/html/Html.roc:580`; `act_box`, `Template.roc:135`; one reply box, `main.roc:76`). Measure each change |
| App wasm is about 70 KB larger than Joy (TodoMVC 156,934 against 86,814, release) | Roc code +39.6 KB, data +11.7 KB, host +11.6 KB, builtins +4.2 KB (7.2). The rest of the Roc code is the lift closures of each zoom and the box workers; the rejected tries in 7.2 made it larger |
| Boxy registration and the layout sidecar: each app that boxes a closure links `roc_boxy_init_embedded` (10.8 KB) and a sidecar of all layouts (TodoMVC 38 KB raw, about 20 KB in the data section) | Joy pays it too. Only a compiler change can remove it (a sidecar with only the boxed layouts, or no registration when the host calls by index). A post-link strip would save about 30 KB, but the linker does not export the boxy symbols |
| The `With` arm of `lift` costs code in each zoom instance: TodoMVC 2.1 KB, jsbench 5.3 KB, stress 50 KB | Few part types with a `Ctx` handler. A smaller `lift_act_with` (minimal captures) was larger (7.2) |
| HTTP headers: the host builds the Roc list. Apps with HTTP save 5 KB to 12 KB; apps without HTTP pay about 0.3 KB (the record fields of the shared reply) | Accepted. Per-effect reply types cost more in total (7.2) |
| `wasm-opt -Oz` is not in the build | -4.6 % on TodoMVC. Add it as an optional release step when binaryen is in `tools/` |
| A destructured tuple or record, or a field read of a record a function only reads, keeps the field shared, so a write copies | Continuation style (`take!`), `match` on the record (`sel_map`). `copies_test` checks it |
| A constant list is static data with refcount 0, so its first write copies | Build large lists from run-time data |
| A root handler makes all scopes dirty (412 hole calls on 100 todos) | Use `on_at` for field writes (11 calls) and `on_shape` for a write that adds, removes or moves items (16 calls for an add). A root handler that changes kept items (toggle all, update every 10th row) still calls all their holes |
| `on_shape` is a promise. A kept item that changed stays stale, and the render law fails | The check host names the item (4.7), but only on the paths a test runs |
| A root write that changes some kept items (edit one item from the root, update every 10th row) refreshes all kept items | A write marker with the changed keys would need a key list back from Roc (4.6, options). Use an item handler for an edit of one item |
| No shape form of `on_list`, of a `Ctx` handler (`On` with `With`), of a reply or of a task | They refresh as a full write. A shape `Ctx` handler needs only a new constructor: `On` has the mode field for both kinds now |
| `on_list` refreshes all items (3,001 hole calls on 1,000 rows) | Use `each_sel` for a selection |
| A root handler that writes the selection (keyboard up and down) is not quiet | Use `on_at(sel_lens, ...)`: quiet, and the `each_sel` fan-out runs |
| The fan-out finds the old and new items with a linear key scan | Host memory only, no Roc calls. A key index would make it O(1) |
| Replies and subscriptions are never quiet or shape | A reply of an `on_at` or `on_shape` handler refreshes as a normal write |
| The debug check sees only what the run did | Run the browser tests in check mode with a test of each path |
| The deep capture check finds only a waiting reply or task as the holder. A deep part that something else holds (for example a value on the stack of a waiting task) is not seen | After an update, replies and tasks are the only holders. The top check (6.7) finds other holders of the top parts |
| The capture check is conservative | An integer equal to a span address, or a stale word in list capacity, can hide a capture. A walk larger than `DEEP_BUDGET` gives no line |
| A capture of constant data is not told (6.7) | A top-level constant copies one time at the first write, with or without a capture |
| MathML `annotation-xml` with an HTML encoding, and `mglyph` or `malignmark` in `mi`, get another namespace than from the HTML parser | Not in `HTML_IN` (6.4). Rare; the nesting check does not compare namespaces |
| A static render of SVG writes an end tag for each element (`<circle></circle>`), never `/>` | Valid in SVG in HTML; the HTML void list applies to all namespaces, and no SVG or MathML tag is in it |
| `switch` rows in a `table` get no `tbody` | The branch is a function of the key, so `el` cannot see its tag. The nesting check names it |
| The nesting check parses in the context of the root element | Use the same root element on the server and in the browser |
| JSPI: on by default in Chrome and Edge 137, Firefox 153 (2026-07-21) and Safari 27 (2026-09-14) | Run in Chromium only. Without JSPI (`WebAssembly.Suspending`, `WebAssembly.promising`) an app with tasks (its wasm imports `js_wait`) does not start: `mount` rejects (5.3, RD1a). An app without tasks needs no JSPI |
| Each wait of a task copies its stack depth out and back (5.3) | About 270 bytes for each level of the recursion of `tasks.roc`. A task that waits often with a deep stack pays for each wait |
| A task that traps (stack overflow, crash) leaks what it allocated | `task_abort` gives the stack back and writes the canary again; the heap of the task is not freed |
| The stack copy needs: no import calls back into wasm, and `run_task` has no frame | `waitEnd` traps when the stack pointer at the resume is not TOP, so a break shows as a trap, not as wrong data |
| Tasks: a task cannot read the model; no shape form | Read the model in `on_click_with` and pass the value (`hash-file` in `tasks.roc`) |
| `TestHost` cannot take the task a handler starts (5.3) | `TestHost.run_task_in!` with the task and the lens of its part |
| Each app imports `env.js_wait` | `runtime.js` and `scripts/prerender.mjs` give it. Other wasm hosts must too |
| Debounce keys are global, as in Joy | Use a key with the item id in an `each` |
| `app.sendPort` in an `onPort` handler runs the host again inside `runEffects` | The effect list is read before the loop. Do not depend on the order |
| A property hole is not written when the model value stays the same and the user typed another value | Same as the Joy virtual DOM |
| Block handles: 32-bit index, 21-bit generation (a `U64` below 2^53) | A slot whose generation wrapped is not reused; at most 2^32 - 1 blocks live at once (one more stops the app). Memory binds first. See docs/GUIDE.md, "Limits of the engine" |
| A failed `assert!` in roc-playwright 0.11.1 waits until the runner timeout (120 s) | A failed browser test shows as TIMEOUT. Read the test name |
| Not ported: pointer events, `stopPropagation`, stack canary check, random, local storage, focus effects | Joy has them |
| Open measurement: hydrated mount against cloned mount on a large page | |

### 8.1 Performance limits after the planned steps

Review of 2026-11-21. The question: with all planned steps done, where is an update still coarser than in Solid or Svelte 5, and where can its cost grow? The rows below stay true after:

| Planned step | Where |
|---|---|
| boink M2 to M4: read and write sets in the host (a hole skips a write with no common path), derived values as generated cached fields, `{#each}` over a derived index list, the op list emitted in place of `Template.lower` | `docs/TEMPLATES_DESIGN.md` 9 |
| Equality gates (`each_eq`, `focus_eq`), gate snapshots coalesced for each frame turn | `docs/gpu/improve-A-model.md` 1.4, 4 |
| Desktop: resolve only after changes, culling in the engine (`each_window`) | `docs/gpu/blitz-design.md` 8.4 |

Evidence labels as in `docs/gpu/blitz-design.md`: **[measured]**, **[source]** (read in the named code), **[inferred]** (reasoning, not checked).

The cost of one update:

| System | What one update costs |
|---|---|
| Virtual DOM (Joy) | The whole view: build the tree and diff it |
| This design today | The holes of the dirty scopes (by write origin and mode, 4.6), one keys call for each list it refreshes, derived values computed again in each hole that uses them |
| This design after the planned steps | The holes whose read paths meet the write set, each derived value computed again once when one of its inputs is written, one keys call for each list it refreshes. Desktop: plus a resolve of the changed elements and of the children of each element on their path (D1, perf pass) |
| Solid, Svelte 5 | The signals written and the effects that depend on them |

The design is the compiled-template family (Svelte, Solid templates, ivi), made fit for one immutable model by writes in place (4.8). After the planned steps it is close to Svelte 5 for root writes; the rows below are where it is not.

#### Engine and Roc code (web and desktop)

| # | Limit | Cost, example | Note |
|---|---|---|---|
| E1 | Read and write sets are static and conservative. A name passed to a function reads its whole path (`visible(filter, todo)` reads all of `todo`). `model` reads and writes everything. `xs.op(...)` reads all of `xs`. `[*]` makes all items of a list one path. Accepted (perf pass, 2026-11-22) | Holes refresh that did not have to. Never a wrong page | [source: `docs/TEMPLATES_DESIGN.md` 5.5]. Accepted: a summary of what each `<script>` function reads would need boink to parse Roc bodies, which P3 does not do on purpose; a wrong summary would be a stale page, a coarse one only costs calls |
| E2 | Code with no write set keeps the scope rule (4.6): L3 views (plain Roc combinators), `Ctx` replies, task writes. Template subscriptions now have their handler's mode and write set (perf pass, 2026-11-22). Since W2 (2026-11-22, `docs/BOINK_WRITES.md` section 7), an L3 view part in `Html.scope(labels, ...)` and a handler with `.writes(labels)` have read and write sets on a host with sets, and a reply or task write of a handler in a scope has the scope's labels (web host): the L3 TodoMVC 218 -> 159 hole calls, stress 5,706 -> 3,440. Hosts without sets, and unlabelled parts, keep the scope rule | A root write with no mode calls every hole of the view: TodoMVC "toggle all" 412 holes [measured, 7.1]. Replies are never quiet or shape (8). Subscriptions were never either: `Template.lower` dropped the mode of a `Sub`'s `On` and the engine used mode 0 and all fields. Now op 8 carries the mode in `n` (boink adds the write set above it), so a template's `<boink:port>`, `every`, `window`, `url` and task-start handlers refresh like its other handlers: stress, the same 363 steps with port messages, hole calls 6,236 -> 6,202 (release) and 4,387 -> 4,071 (release-ops) with the same DOM [measured, `scripts/boink-ops-diff.sh`]. L3's helpers pass mode 0, so L3 is unchanged | Accepted for the rest: a reply is user Roc code `Model -> Model` (at the root) that boink does not parse (5.5), so it has no write set; in an item it already writes only the item (scope rule, `Ctx.zoom`). L3 cannot have a write set without a model type that tracks writes |
| E3 | A root write that changes some items is O(n), unless it is a reporting map. Done for `xs = xs.map(f)` and `xs = xs.map_with_index(f)` (PF E3, boink 0.0.5); an opaque write (`model = f(model)`, `xs = g(xs)`) stays O(n) (accepted, perf pass 2026-11-22) | `todos = todos.map(...)` as a statement reports the changed items and one mask of the changed fields (`patch`, docs/BOINK_WRITES.md 3.4): the engine refreshes only those items, and in them only the holes that read a changed field, with no keys call unless a key field changed. jsbench "update every 10th row" at 1,000 rows (`examples/jsbench`, `tests/e2e/jsbench_l3_test.roc`, check host with sets): 3,002 hole calls and 1,000 keys calls as a write of the whole list, 100 calls (the label hole of the 100 changed rows) and 0 keys calls as `rows = rows.map_with_index(...)` [measured, PF4]. In `examples/rows`, a map of `n` over 2 rows calls the 2 `bump` holes (no keys call, no await starts again), and a map of `q` starts the 2 awaits again, which read it. The same change as a plain write calls 3,002 holes at 1,000 rows and 30,002 holes (7.1 to 7.7 ms) at 10,000 rows [measured 2026-11-22: release builds of examples/jsbench_l3/app.roc and examples/jsbench at --opt=speed, median of 7, headless Chromium] | Boink compares the old and the new item in the fields that the template reads (generated `boink_same_<list>`, no Roc body is parsed), so the cost is O(n) compares in Roc (the walk writes every item in place) and O(changed) in the engine and the DOM. A write that changes a key field, an item type with an opaque field, a lambda that reads the list, or a handler that writes the list in another way too, is a plain write with the full refresh. `boink explain` gives the reason and notes a full write of a list that a map could refresh. DVUI reconciles in full for a `patch` (its view lowering has no field table). A handler in an item still writes one item |
| E4 | Derived values are computed from nothing again. Accepted (perf pass, 2026-11-22) | A cached field `left = todos.keep_if(...).len()` is O(n) after each toggle of one todo [inferred]. An `{#each}` over a derived index list computes the list and its keys again, O(n), after each write to its source | Accepted: the same as a Solid memo or Svelte `$derived`. Only incremental computation (a fold over the changes) avoids it, and that needs the changed items (E3) |
| E5 | Each refresh of a list after a write to the list calls its keys hole: a `List(Str)` of all n keys, allocated by Roc and compared by the host, also for a shape write. Reduced for edit statements (W5, PF E5.1, boink 0.0.5); accepted for the other writes (perf pass, 2026-11-22) | Append one row to 1,000: 1,001 keys made and compared [source: 4.6, shape writes]. A quiet write skips it, and with read sets (templates) so does any write that misses the fields the keys read (`same_list` in `reconcile`). An edit statement reports its change, so the host keeps its keys: `append`, `remove`, `swap`, `update` and a `map` call no keys hole for the kept items (jsbench: update every 10th row 1,000 keys -> 0, swap 0, append 1,000 keys for the 1,000 new rows). `xs = xs.keep_if(p)` and `drop_if` report the removed indexes, and the engine frees k of n items in one pass, O(n + k) [PF1 test, 1,000 of 2,000] | Solid `<For>` is O(n) too, but compares references and allocates nothing. What is left is a write that is not a statement of the list (`model = f(model)`, a reply, a task write), and a sort. Typed integer keys (E5.2) and incremental derived sources (`{#each xs.keep_if(f)}`, E5.4) are not built: the keyed tables design (docs/BOINK_TABLES.md) |
| E6 | Hole values are strings | Each call formats its value (`to_str` of a number) and the host compares bytes, also when the value did not change. Up to 23 bytes (11 on wasm32) a `RocStr` is inline, with no allocation [source] | Accepted: one value type keeps one box worker (4.2) |
| E7 | Gone (C2): an `each_with` has no fingerprint; a write that reaches its outer fields or shared state refreshes all items | O(size) of the fields; a `List` field is the worst case (`docs/TEMPLATES_DESIGN.md` Q2). With read sets the fingerprint hole has the outer fields as its read set, so a write that misses them does not call it (`watchChanged`): examples/outer, 100 rows that read a list of 10,000 strings, a keystroke in an unrelated input calls 2 holes and takes under 0.1 ms; with the skip removed, 3 holes and 1.8 ms (median of 41, 0.8 ms min, release-ops, --opt=speed) [measured]. tests/e2e/outer_test.roc checks the count (boink-e2e, ops flavor) and fails without the skip | W6 (2026-11-24): every web host has sets; `each_shared` is gone, and an `each_with` under a pair scope (or with a set in its op) calls no fingerprint (W4). An unlabelled `each_with` watches all and keeps it: the template view flavor has no labels |
| E8 | ~~**The `switch` template cache never shrinks, and a lookup is a linear scan**~~ Fixed (perf pass, 2026-11-21) | Was: `branchTemplate` scanned every entry and compiled one template for each new key, kept until exit; boink lowered `{#key e}` to `Switch(e, \|_\| ...)`, so a counter key compiled the same branch again for each value. Now: `Switch` has a kind (`Switch(1, e, \|_\| ...)`, `View.remount`, op 6 with `n` 1): the host compiles the branch one time and remounts it on a new key. Entries are found by hash (`hostlib/engine/engine.zig` `findEntry`); the engine counts live blocks per template, keeps at most 16 entries no block uses (a toggle between a few keys compiles each branch one time) and frees the oldest past that: its templates (their indexes and node handles are used again), the entries of the switches in them and the Roc op list (`dropLowered`, web host). `tests/e2e/keys_l3_test.roc` (examples/keys_l3/app.roc), before -> after: 3000 new keys on a remount and a switch: live templates 604 -> 6604 before, 20 -> 20 after; heap 0.60 -> 6.08 MB before, 70,992 -> 71,328 B after 9000 keys. A shift of 2000 rows, each with a switch on its own value: 15.2 M entries looked at (about 7600 per lookup), 40 to 48 ms before; about 1.8 per lookup, 8 to 10 ms after. Cost: about 3 KB of host code (L3 jsbench release 66,522 -> 69,636 B at `--opt=size`, L3 TodoMVC 98,005 -> 101,128 B, TodoMVC template 88,384 -> 91,496 B), of which 110 B are Roc code [measured] | The desktop adapter (`platforms/blitz/engine`) keeps every lowered op list until exit (`LOWERED`): it needs a `dropLowered` hook for its Roc memory to stay flat too; its templates are freed already |
| E9 | Write modes are promises. Accepted (perf pass, 2026-11-22) | A wrong `quiet` or `shape` hint in hand-written L3 code leaves the page stale in a release build. Only the check host sees it, and only on the paths that tests run (4.7) | boink infers modes that are right by construction (`docs/TEMPLATES_DESIGN.md` 5.6), so templates do not have this risk. W6 (2026-11-24): the quiet hint is gone from `Html` (`.quiet()`, the `on_at` family); L3 states labels instead (`.writes(...)`, item labels `rows[].f`), whose promise the check host verifies (`read set`, `item label` lines). `on_shape` stays a hint |
| E10 | Writes in place need unique references. Accepted (perf pass, 2026-11-22) | One more reference (a capture, a destructured record, a kept old model) makes an O(1) write a copy of the part, with no message in a release build | The capture check (6.7) and `copies_test` (7.4) see only what tests run. Accepted: this comes with Roc's memory model |
| E11 | One thread runs all Roc code. Accepted (perf pass, 2026-11-22) | Holes, handlers and the compute of task writes run on the main thread. Tasks are fibers with an 8 ms budget (`docs/gpu/blitz-design.md` 5.2), so a long pure computation with no wait delays the frame [source] | Accepted: no parallel Roc. Move heavy work behind a hosted function on an IO thread |

#### Desktop (Blitz)

| # | Limit | Cost, example | Note |
|---|---|---|---|
| D1 | The resolve after a change costs as much as the change's path and its siblings, not the mounted document (**fixed in the perf pass**, 2026-11-21) | Before: `resolve` walked the document (rounding and box construction visited every node): 11 to 12 ms at 10k rows with no change, 13 to 16 ms after one change [measured, `tests/blitz/perf`]. After: a resolve with no change is O(1) (under 1 µs at every size); one text, class or `style` change in a list of 10k rows 1.9 to 2.2 ms, of 2k rows 0.3 to 0.5 ms; an unculled 10k-row list's wheel step 0.16 ms (was 17.4) [measured]. What is left: one pass over the children of each element on the path (Taffy's algorithm over cached layouts, about 100 ns per child; style and damage scans; construction damage goes to every ancestor), and an insert rounds the rows it moves again (4 to 6 ms at 10k flat rows) | Blitz patches 0016 to 0018 (`platforms/blitz/patches/blitz`, upstream-first, not sent), counter test `resolve_visits_follow_the_change` and `incremental_matches_fresh` (`platforms/blitz/host/src/perf.rs`); `docs/gpu/blitz-design.md` 12, Perf pass |
| D2 | Culling covers only `each_window` lists, with a fixed row height first | A large DOM that is not such a list (a long document, a wide table, a tree, nested lists, a large `switch` branch) is mounted in full: about 190 ms and the memory of every node at 10k rows. After D1 its unchanged off-screen parts cost nothing in a resolve; what grows with it: the per-sibling passes of D1, paint's visit of every child of a visible container (1.3 to 1.7 ms at 10k rows, culled by box), tables (a cell's content change rebuilds and lays out the table: 30 ms at 10k rows of 3 cells) and the AccessKit tree, built whole each frame while an assistive technology listens [measured, perf pass] | A content-visibility skip would help only the mount after D1 and needs size estimates Blitz lacks: not done. Measured row heights are a later step (8.4) and change the shared `Lift` code |
| D3 | A full CSS engine for each element | Each node has Stylo computed styles, a Taffy node and Parley text layout: more memory and work for each node than a native retained toolkit [inferred] | Accepted for a DOM byte-identical to the browser's and one render law for both platforms (`docs/gpu/blitz-design.md` 2.4) |
| D4 | Style holes are joined into one `style` attribute | A change of one property writes the whole string (`writeStyle`, `platforms/blitz/engine/engine.zig:189` [source]), and Stylo parses the whole inline style again. It costs what a class change costs: 1.8 to 2.1 ms against 1.9 to 2.2 ms at 10k rows, 0.03 to 0.06 ms at 200 [measured, perf pass]: the restyle and relayout dominate, not the parse | **Accepted** (perf pass): one op per property needs the shared engine to say which style hole changed |
| D5 | Strings are copied two times: engine to op arena, arena to `blitz-dom` | Small next to the Roc calls and the resolve [inferred] | Accepted for the op buffer's reasons (`docs/gpu/blitz-design.md` 2.4) |
| D6 | Roc code, the op applier, `resolve` and the Vello scene build share the main thread | A slow resolve (D1) delays input and the next handler | Inherent to Blitz's single-document model |

#### Where to look first

| Order | Row | Why |
|---|---|---|
| 1 | E8 | Memory that grew without bound in a long session with `{#key}` or a `switch` on ids. Done |
| 2 | D1, D2 | The only rows that missed a 60 fps frame at sizes apps reach (10k nodes). D1 done (a change at 10k rows resolves in about 2 ms, was 13 to 16 ms); what still grows with the document is in D2 |
| 3 | E3 | Root writes to some rows of a large list: O(n), and a list copy with gates. Accepted, with numbers |
| 4 | E2 | Hand-written views and replies stay on the scope rule. Template subscriptions fixed; the rest accepted |

## 9. Repository layout

| Path | Content |
|---|---|
| `package/` | Boink package: `Out`, `Lens`, `Ctx`, `Attr`, `Html`, `TestHost`, `Await`. `core.roc`: header for the block platform |
| `tests/unit/TodoMvc.roc`, `tests/unit/CtxTyping.roc` | TodoMVC render-law and cost expects; `Ctx` typing check |
| `platforms/web/` | `main.roc` (contract, `ctx_for`), `Host.roc` (hosted functions), `release.roc` (generated) |
| `platforms/web/law/check/`, `platforms/web/law/release/` | The `law` package: `Html.render`, or "" in a release build |
| `platforms/web/host/` | `host.zig` (the engine's web parameters, effects, tasks, replies), `ops.zig`, `roc_platform_abi.zig` (generated); the engine itself (`engine.zig`, `compile.zig`, `keyed.zig`, `lis.zig`) is in `hostlib/engine/`, shared with the desktop host |
| `platforms/web/www/` | `runtime.js`, `index.html`, `serve.mjs` (dev server with `/quote`, `/echo`, `/slow`, `/after/<ms>`, `POST /upload`, and `<!--ssr-->` pages) |
| `examples/` | `counter`, `blocks`, `todomvc/` (with the 15 Joy TodoMVC browser tests), effect apps (`time`, `debounce`, `fetch`, `keyboard`, `ports`, `navigation`, `modal`, `upload`, `subs`), `copies`, `jsbench`, `promises`, `hydrate/`, `svg/` (SVG and MathML parts, hydrated), `await`, `tasks` (concurrent tasks, all waits), `tables`, `review`, `stress` |
| `tests/e2e/` | Browser tests (one `*_test.roc` for each example, plus `calculator`), `Browser.roc`, `run.roc` |
| `tests/native/` | TestHost programs that need no browser (`await_block`, `await_swap`, `task_logic`) with `.expected` goldens, run by `zig build e2e-native` |
| `hostlib/` | Host code of the block host, and the engine the hosts share |
| `examples/calculator/` | Calculator |
| `experiments/` | `blocks-sim` (block template simulation), `platform-sketch` (first `Ctx` contract), `signals-sim` (revision 1 and the benchmarks of 4.8). Superseded by `package/` and `boink/` |
| `scripts/` | `roc-build-app.sh`, `e2e-web.sh`, `bench.sh`, `bench.mjs`, `prerender.mjs`, `fetch-tools.sh` |

## 10. Build, test, bench

| Command | Result |
|---|---|
| `tools/zig/zig build` | Block check host and release host, `release.roc` |
| `tools/zig/zig build web-apps` | The examples into `build/<opt>/`, plus static renders of `<!--ssr-->` pages |
| `tools/zig/zig build test` | `roc test` (package 121, Boink platform 22 expects), Zig tests (`compile.zig` 10, `keyed.zig` 6, `hostlib`) |
| `tools/zig/zig build test -Dsmall-buffers` | Same with tiny host buffers |
| `tools/zig/zig build e2e-web` | The browser suite (headless Chromium, port 8788) |
| `tools/zig/zig build e2e-web-1`, `e2e-web-2` | Its two parts (`tests/e2e/parts.txt`), one at a time (same port) |
| `tools/zig/zig build bench` | 7.3, the block host alone. Same port as `e2e-web`: do not run both at once |
| `tools/zig/zig build web-apps -Dboink-release` | Block examples without the law check (release host) |
| `tools/zig/zig build release` | Release bundles in `dist/<version>/` (`scripts/release.sh`): `boink-signals` (this platform, release host), `boink-signals-check` (check host), `boink` (`packages/core`), `boink-html` (`packages/html`) |

Options: `-Dopt=speed|size|dev`, `-Dsmall-buffers`, `-Droc=<path>`, `-De2e-web-port`, `-Dboink-release`.

Leak check: `tests/e2e/stress_l3_test.roc` runs 400 random clicks with a fixed seed (render law and promises after each), then add and remove cycles with HTTP, debounce, digest, timer, task and port subscription in each item. Live blocks, running subscriptions and `heap_live` must be the same after each cycle.

## 11. History

| Stage | Work | Where |
|---|---|---|
| Zig host | Joy host ported from Rust to Zig 0.17 | `ac5fbc1` |
| Revision 2 | Nightly 2026-10-11; block templates replace the vdom-with-lens-slots plan (4.8) | `8d57b99` |
| Stage 1 | `Cont` on Joy, calculator (3.2) | before `8d57b99` |
| Step 1 | Package: `Html`, `Lens`, combinators, static and test backends, `Ctx` reply typing | `187ac78` |
| Step 2 | Platform `boink/`, block host, `hostlib/` split, render law in the browser | `187ac78` |
| Step 3 | Typed `Ctx` effects, subscription nodes, Joy effect tests ported | `187ac78` |
| Step 4 | Size: no `Box` in the package, template compiler in Zig (TodoMVC 455,887 to 209,660 bytes, speed check). Copies fixed. Benchmark | `187ac78` |
| Step 4b | `each_sel` and quiet `on_at` handlers ("select row" 3,001 to 7 hole calls) | `187ac78` |
| Step 5 | Debug check of the promises, hydration, JSPI tasks (experimental) | `187ac78` |
| Step 6 | Templates by DOM calls, implied `tbody`, nesting check, model capture check, `Await.sleep!`, tasks in `TestHost` | working tree |
| Review | 7 bugs fixed with tests (`review_l3_test`), leak check (`stress_l3_test`) | working tree |
| Cleanup | `LIVE_BYTES` counted in the check host only; `roc fmt`; this document consolidated | working tree |
| SVG parts | A template gets the namespace of the element it is cloned in (`childNs`, `fragOf`); property holes on SVG elements write only the attribute; the render law compares namespaces. `svg_l3_test` (before: `Mismatch(Namespaces, "14 0 3")` in its first form, 14 SVG and 3 MathML elements in the HTML namespace) | working tree |
| Shape writes | Mode bit 4, `on_shape`, `on_click_shape`, `Write` in the host and `TestHost`, shape line of the debug check. TodoMVC add 412 to 16 hole calls, clear completed 480 to 12; jsbench append 6,002 to 3,002, swap 3,002 to 2 | working tree |
| Deep capture check | The model capture check finds a part at any depth that a waiting reply or task holds, with the depth and path (6.7). Seamless slices decoded with the low-bit tag of this nightly. Free spans not sealed in the check host. `promises.roc`: `item`, `nested`, `string`, `task` (each a line), `copy`, `constant` (no line). Before: `promises_test`: `Mismatch(ItemCount, "4")` | working tree |
| Concurrent tasks | Many tasks wait at the same time: a wait copies the stack of the task to the heap and back (5.3); `task_abort` after a trap. One `wait!` (`js_wait`) for all waits; new waits `digest!`, `digest_file!`, `now!`, `current_url!`, `port_call!`. `TestHost.run_task_in!`. `tasks_l3_test`; `await_test` changed (`ChainWhileSlow`). Before: `tasks_l3_test`: `Mismatch(BothWait, "1 true")` (the one-at-a-time queue) | working tree |
| Size | Wasm size work (7.2): iterative lowering, one `Hole` and one `On` variant, no `Out.Flag`, `Ctx` with `send!`, `say!`, `send_task!`, one reply record for all effects, HTTP headers split in the host. App API unchanged. TodoMVC speed release 181,945 to 156,934; sum of 22 apps -296,504. Benchmark in the noise (7.3) | working tree |

## Appendix A. Break checks

Each row: a deliberate break, run, then reverted. The test named fails. A failed `assert!` shows as a timeout (8). The `promises_test` counts of the keyed and capture rows are from before the shape stage, which added one line before those steps: the same breaks now give counts one higher.

| Area | Break | Test that fails |
|---|---|---|
| TestHost | A refreshed hole keeps its old value | `roc test reference/cont/main.roc`: 9 render-law expects |
| TestHost | Refresh every item, not only the hot item | 3 cost expects (toggle, edit, nested each) |
| TestHost | No write for moved items | reverse reconcile expect |
| TestHost | No `focus_keyed` skip | `focus_keyed` cost expect |
| TestHost | `remove_if` removes the next index | 4 expects: nested each, TodoMVC delete and edit |
| TestHost | No `"` escape in attribute values | escape expect |
| TestHost | `show` never hides / `switch` never changes | 3 / 2 TodoMVC expects |
| TestHost | No selection fan-out | `each_sel` select cost expect |
| TestHost | Quiet ignored (`refresh_all`) | 5 expects (`on_input_at`, `each_sel`, quiet item, TodoMVC typing and filter) |
| TestHost | Quiet refresh skips the hot item | `on_input_at` in an item expect |
| TestHost | Quiet when any handler is quiet | 2 expects (mixed handlers, `each_sel` item writes) |
| TestHost | No list path for `OnUp` | `on_list` expect |
| TestHost | `write` keeps the old live tree | `task_logic_test`: `Mismatch(Chain, ...)`; 1 expect |
| Types | `on_click_select` in a plain `each` item; a forged `Html.Sel` | Type mismatch |
| Types | An item reply that writes the root model; a `focus` reply with a wrong field type; a reply of the wrong payload type | Type mismatch (`CtxTyping.roc`) |
| Types | `import pf.Host` in an app | "package module is private" |
| Package | `is_row` without nested slots | filtered table expect (`packages/html/Html.roc`) |
| Package | `Html.el` without the implied `tbody` | `tables_test`: `Mismatch(OneBody, "0 4")`; `hydrate_l3_test`: `Mismatch(Hydrated, "false")` |
| Lowering | Adjacent static texts are separate nodes | `roc test` adjacent-text expect; 1 `compile.zig` test |
| Lowering | Mode ignored (always code 20) | 2 expects in `platforms/web/main.roc` |
| Compiler | Style holes not last | 1 `compile.zig` test |
| Compiler | Quiet when any handler of the event is quiet | 2 `compile.zig` tests |
| Compiler | `EACH_SEL` not skipped under a void element | `compile.zig` selection test |
| hostlib | `markStay` marks nothing | 4 `lis` tests, `keyed.zig` tests |
| Host refresh | A refreshed cell keeps its old value | `blocks_l3_test`: `Mismatch(ItemWrite)`; TodoMVC `edit_test` |
| Host refresh | Refresh every item (`hot = null`) | `blocks_l3_test`: `Mismatch(ItemWriteCalls)` |
| Host refresh | No `focus_keyed` sibling skip | `blocks_l3_test`: `Mismatch(KeyedSkip)` |
| Host refresh | No MOVE for items off the LIS | `blocks_l3_test`: `Mismatch(Reverse)` |
| Host refresh | No list-scope origin for `on_list` | `jsbench_l3_test`: `Mismatch(SelectMoves, "2,4")` |
| Host refresh | No selection fan-out | `jsbench_l3_test`: `Mismatch(SelectMoves, "2")` |
| Host refresh | Quiet ignored (`refreshAll(false)`) | `blocks_l3_test`: `Mismatch(QuietCalls)`; `jsbench_l3_test`: `Mismatch(SelectCalls, "3002")` |
| Host refresh | A quiet refresh skips the hot item | `blocks_l3_test`: `Mismatch(QuietItem)` |
| Host refresh | `inFan` reads one global old key | `review_l3_test`: `Mismatch(NestedSelect)` |
| Host blocks | Slots that wrap go back on the free list | `review_l3_test`: `Mismatch(LateReplyDropped)` (trap) |
| Host blocks | No live and generation check for a reply | `blocks_l3_test`: `Mismatch(ReplyDropped, "0")` |
| Host blocks | The `Ctx` gets the handle of a `show` part | `review_l3_test`: `Mismatch(ReplyAfterHide, "0 2")` |
| Host leaks | `freeBlock` does not free the cell texts | `stress_l3_test`: `Leak(...)` |
| Host leaks | A dropped reply is not freed | `stress_l3_test`: `Leak(...)` |
| Subscriptions | No `UNSUB` in `freeBlock` | `subs_test`, `time_test`, `keyboard_test`, `ports_test`: `SubStillRunning` |
| Subscriptions | A sub runs with the root env | `subs_test`: `ItemsDoNotTick` |
| Effects | A new `debounce!` keeps the old timer; `cancel!` does nothing | `debounce_test` |
| Effects | A timeout reports status 0; no response headers | `http_test` |
| Effects | `show_modal!` does not call `showModal` | `modal_test` |
| Effects | `port_send!` does nothing | `ports_test`: `OutgoingPortWrong` |
| Effects | File id and size swapped | `upload_test` |
| Effects | `current_url!` never replies; no `popstate` listener | `navigation_test` |
| Effects | No key filter for `keyboard` | `keyboard_test` |
| Copies | Old list kept for a fallback; `_ => a` fallback; read then `over` in a `Ctx` handler; `take!` gives a tuple | `copies_test`: `Copied(Item)`, `Copied(Focus)`, `Copied(ItemCtx)` |
| Copies | `sel_map` with field access | `copies_test`: `Copied(SelItem)` |
| TestHost | Shape ignored (`write_of` gives `Full` for bit 4) | 6 expects: 3 shape expects in `TestHost.roc`, TodoMVC add, keydown and clear completed |
| TestHost | A shape refresh skips the hot item | nested shape expect (`on_click_shape` in an item) |
| TestHost | Shape not passed to the refresh of the hot item (nested list refreshed in full) | nested shape expect |
| TestHost | A shape refresh skips the selection fan-out | `each_sel` shape expect |
| TestHost | Shape when any handler is shape | mixed shape expect (and the 2 mixed quiet expects) |
| Lowering | Mode bit 4 dropped (`20 + m.bitwise_and(3)`) | shape code expect in `Template.roc` |
| Compiler | Shape when any handler of the event is shape | `compile.zig` shape mode test |
| Host refresh | Shape ignored (`refreshAll(.full)`) | `jsbench_l3_test`: `Mismatch(SwapCalls, "3002")`; TodoMVC `add_test`: `AddShouldSkipKeptTodos("20")` |
| Host refresh | A shape refresh skips the hot item | `blocks_l3_test`: `Mismatch(ShapeItem, "i1:10 i2:100 i3:1 t1 u1")` |
| Debug check | No duplicate key check | `promises_test`: `Mismatch(DupCount, "0")` |
| Debug check | No `verify` after a quiet refresh | `promises_test`: `Mismatch(QuietCount, "1")` |
| Debug check | A keyed skip does not set `DBG_SKIP` | `promises_test`: `Mismatch(KeyedCount, "2")` |
| Debug check | A shape skip does not set `DBG_SKIP` | `promises_test`: `Mismatch(ShapeCount, "2")` |
| Debug check | A kept item gets no shape reason | `promises_test`: `Mismatch(Shape, "broken promise: host: a refreshed scope is stale: a hole changed from \"k1\" to \"k1 changed\"")` |
| Debug check | `verify` reports equal values | `blocks_l3_test`, TodoMVC `add_test`: render law with a promise line |
| Debug check | `verifySlot` verifies a hidden part | `review_l3_test`: `Mismatch(HiddenPart)` (trap) |
| Capture check | `dbgCapture` returns at once | `promises_test`: `Mismatch(ItemCount, "4")` (before the deep check: `Mismatch(CaptureCount, "3")`) |
| Capture check | Top check: no count of references inside the model (`countInside` not called) | `promises_test`: `Mismatch(ShareClean, "5")` |
| Capture check | Top check: no search for the holder (`holds` not called) | `promises_test`: `Mismatch(CaptureOnce, "10")` (a told reply is told again as "something outside the model") |
| Capture check | The capture check of `HEAD` (top spans only, no deep walk, free spans sealed) | `promises_test`: `Mismatch(ItemCount, "4")` |
| Capture check | No deep check (`dbgDeep` not called) | `promises_test`: `Mismatch(ItemCount, "4")` |
| Capture check | Deep check: no holder spans (each reply skipped) | `promises_test`: `Mismatch(ItemCount, "4")` |
| Capture check | Deep check: no count of references inside the model (only the first) | `promises_test`: `Mismatch(Item, "... at depth 2 (path +80 > +0; refcount 3, 1 in the model) ...")` |
| Capture check | Deep check: told replies stay in the holder walk | `promises_test`: `Mismatch(String, "... at depth 2 (path +20 > +0; ...")` (the `nested` line again) |
| Runtime | Templates by `<template>.innerHTML` | `tables_test`: TypeError at the "nest" step |
| Runtime | Render law with the HTML parser | `tables_test`: `Mismatch(NestedLaw, "1 6")` |
| Runtime | No `painting` check in `onEvent` | `review_l3_test`: `Mismatch(SortedMove)` |
| Runtime | No focus given back after a MOVE | `review_l3_test`: `Mismatch(FocusKept, "")` |
| Runtime | Ancestors run for an event that does not bubble | `review_l3_test`: `Mismatch(BlurOnlyOnTarget, "1")` |
| Hydration | Clone after a match | `hydrate_l3_test`: `Mismatch(SameNodes, "false")` |
| Hydration | No split of the hole text or of the static text | `hydrate_l3_test`: `Mismatch(Hydrated, "false")` |
| Hydration | No new anchor after a slot | `hydrate_l3_test`: `Mismatch(ShowBeforeItems, "")` |
| Tasks | `run_task` without `WebAssembly.promising` | `await_test`: `Mismatch(Waiting, "0")` |
| Tasks | `finish_task` with the root env | `await_test`: `Mismatch(ItemWrite, "i1 i0")` |
| Tasks | `on_click_await` keeps the model of the click | `await_test`: `Mismatch(Done, "loading")` |
| Tasks | Sleep (kind 2) resolves at once | `await_test`: `Mismatch(Sleeping, ...)` |
| Runtime SVG | All namespace changes out (`runtime.js` of `f9fa5f3`) | `svg_l3_test`: `Mismatch(MountLaw, "1")`; the first form of the test (no `MountLaw` step): `Mismatch(Namespaces, "14 0 3")` |
| Runtime SVG | CLONE builds in the HTML namespace (`fragOf(t, HTML_NS)`) | `svg_l3_test`: `Mismatch(MountLaw, "1")` |
| Runtime SVG | No `HTML_IN` (children of `foreignObject` and `mtext` are SVG and MathML) | `svg_l3_test`: TIMEOUT (the mount throws: `Cannot read properties of undefined (reading 'childNodes')`, an SVG `input` takes the nodes after it) |
| Runtime SVG | PROP writes the property of an SVG element | `svg_l3_test`: `Mismatch(Rect, "rect svg 0")` (TypeError, no `width`) |
| Hydration | Adoption with the HTML fragment (`fragOf(t, HTML_NS)`) | `svg_l3_test`: `Mismatch(Hydrated, "false no <lineargradient> at template path 0")` |
| Tasks | The one-at-a-time queue in `runTask` | `tasks_l3_test`: `Mismatch(BothWait, "1 true")` |
| Tasks | `waitEnd` does not copy the stack back | `tasks_l3_test`: `EvaluateError("Target crashed ")` |
| Tasks | No stack switch: no `setSP(top)` in `waitBegin`, no check, set and copy in `waitEnd` | `tasks_l3_test`: `EvaluateError("Target crashed ")` |
| Tasks | `task_abort` does not set the stack pointer back | `tasks_l3_test`: `Mismatch(AliveAfterOverflow, "count 4")` |
| Tasks | `task_abort` does not write the canary again | `tasks_l3_test`: `Mismatch(Canary, "0")` |
| Waits | `digest!` always uses SHA-1 | `tasks_l3_test`: `Mismatch(Digest, "digest: a9993e36...")` |
| Waits | Kind 4 reads the wrong file (`files.get(num + 1)`) | `tasks_l3_test`: `Mismatch(DigestFile, "file: failed")` |
| Waits | Kinds 5 and 6 swapped in `now!` and `current_url!` | `tasks_l3_test`: `Mismatch(Now, "false")` |
| Waits | A missing port handler gives status 200 | `tasks_l3_test`: `Mismatch(PortCall, "port: 42 ")` |
| TestHost | `run_task_in!` drops the write | `task_logic_test`: `Mismatch(Waits, "<ul><li>a: </li><li>b: </li></ul>")` |
| TestHost | `scripted` uses key "URL" for kind 5 | `task_logic_test`: `Mismatch(Waits, "... 0 /here 42 none ...")` |
| Host | `headerList` keeps the tab in the header value (`value` starts at the tab, not after it) | `http_test` (timeout: the header check fails); the correct build passes |
