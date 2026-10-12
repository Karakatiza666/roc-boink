# Roc Shpadoinkle with Signals: Technical Design

Status: design draft, revision 2, 2026-10-12. Roc nightly `2026-10-11-7d256b9`, Zig 0.17.0, Joy `0.34.0` (fork), joy-html `0.17.0`.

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
| Effects | Typed `Ctx(s)` methods on private hosted functions (from Stage 2) |
| Subscriptions | Nodes in the view (`every`, `on_window`). They start and stop with their block |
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
| Render | Each update runs `render(model)`, builds a full tree, diffs it against the old tree | `platform/host/host.zig:1608` (`renderCurrent`) |
| Diff | Keyed children, LIS, one REORDER op | `platform/host/host.zig:1345` (`diff`), `:1415` (`diffChildren`) |
| Lazy | Skips a region when the thunk's function and capture bytes are equal | `platform/host/host.zig:1007` (`lazySame`) |
| Effects | Closed union `Effect(msg)`, written to a buffer for `runtime.js` | `platform/platform/Effect.roc`, `platform/host/host.zig:1789` (`runCmds`) |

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
| `show` | `(s -> Bool), Html(s) -> Html(s)` | conditional |
| `switch` | `(s -> Str), (Str -> Html(s)) -> Html(s)` | `eitherH`, routes. The host caches one template for each key |
| `focus_try` | `Lens(s, Try(a, e)), Html(a) -> Html(s)` | `liftMC` |
| `every`, `on_window` | `U64, (s -> s) -> Html(s)`, `Str, (Str, s -> s) -> Html(s)` | subscriptions |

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
| Static | `render(view, model) : Str`. Call every hole one time | Simulated (`experiments/blocks-sim/main.roc:160`) |
| Live (wasm host) | Mount: clone templates, fill cells. Event: run the handler, refresh dirty scopes | Simulated in Roc (`mount`, `refresh`, `:185`, `:232`). Zig host planned |
| Test | Pure. Mount to a tree, fire handlers by position or selector, compare with `render` | The simulation is a first version |
| Hydration | Static HTML from the server, then the live host adopts the nodes by template path | Later |

### 6.6 Update rule

A handler runs in a block. Its env is the write origin. After the write:

| Scope | Refresh? | Reason |
|---|---|---|
| Ancestors of the origin (up to the root) | Yes | They can read the whole part that changed |
| The origin and its descendants | Yes | They read the changed part |
| Other items of the same `each` | No | An item reads only its own item. The write went to a different index. The types make this true |
| Sibling `focus` scopes with a different key | No | Only for `focus_keyed(key, lens, html)`. The user states the lenses are disjoint |
| Sibling unkeyed `focus` scopes | Yes | Two lenses can overlap. No key, no skip |

Refresh of a hole: call it, compare with the cell, write the DOM only when the value changed. Refresh of an `each`: call the keys hole, reconcile by key with LIS, mount new items, remove old items, then refresh the items the rule selects.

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

The root click calls every hole: a root handler has no lens, so all scopes are dirty. This costs one closure call and one string compare per hole, with no tree allocation. Put root fields behind `focus_keyed` when it matters.

### 6.7 Rules

| Rule | Reason | Enforcement |
|---|---|---|
| Handlers and holes do not capture the model | A capture keeps the old model, so each write copies (5.1) | The model comes as an argument. A debug host can check the count before a write |
| Lenses use `over` | `get` then `set` copies (5.1) | The `Lens` type has no `set` |
| `focus_keyed` keys show real disjointness | A wrong key skips a changed scope | Convention. The debug host can compare with a full refresh |
| Keys of an `each` are unique among siblings | Reconcile matches by key | The debug host checks |

## 7. Effects

From Stage 2 (`experiments/platform-sketch/`), with one change: the handler gets the state.

| Topic | Design |
|---|---|
| Handler | `on_click_with(\|s, ctx\| ...)` has type `s, Ctx(s) => s`. It reads the state, starts effects, returns the new state |
| Reply | Each `Ctx` method takes a reply `X -> (s -> s)`. The host applies it to the state at reply time |
| Type safety | Hosted functions take `Box` with a free type variable, so they stay private. Only `Ctx(s)` calls them. Tested in Stage 2: a reply of the wrong type gives "type mismatch" (`experiments/platform-sketch/platform/Ctx.roc:4-5`) |
| Reply target | The reply carries the block handle. The host finds the current env at reply time, so a moved item still gets its reply |
| Removed block | The reply is dropped. Shpadoinkle applies it anyway, but here the target does not exist |
| New JS feature | One hosted function in Zig, one `Ctx` method. `runtime.js` and its effect buffer stay |

## 8. Platform and host

### 8.1 Contract

```roc
platform ""
	requires { [Model : model] for init! : Str, Ctx(Model) => Model, view : Html(Model) }
```

| Joy | Block platform |
|---|---|
| `Model`, `Msg`, `init`, `update`, `render`, `subscriptions` | `Model`, `init!`, `view` |
| `render` runs on each update | `view` is read one time, at start |

### 8.2 Host (Zig)

```
dispatch(handler id)
  -> (block, fn) -> fn(model, env, 0) = New(model')      in place, model stays unique
  -> refresh dirty scopes (6.6)                          hole calls, cell compares
  -> ops                                                 SET_TEXT, SET_ATTR, CLONE, INSERT, MOVE, REMOVE
runtime.js applies ops by node handle
```

| Part | Source |
|---|---|
| Allocator, spans, `roc_*` callbacks, stack canary | Joy host, shared (`platform/host/host.zig:52-345`) |
| Effect buffer, `runCmds`, dispatch of effect replies | Joy host, shared. Effect data changes to hosted functions |
| String interning for op strings | Joy host (`platform/host/host.zig:537`) |
| LIS reorder | Joy host `diffChildren` middle part, reused for `each` |
| Template compiler | New. Walks a static subtree one time, writes an HTML string and hole paths. Cached by node address |
| Blocks and cells | New. One block for each mounted template instance: handle, env, parent, cells, child blocks |
| Removed | `diff`, `lazy*`, `renderCurrent`, `syncSubs`, the pre-order index walk in `runtime.js` |

| Ops and DOM | Choice | Reason |
|---|---|---|
| Node address | Integer handle into a JS array | Pre-order indexes change when lists change |
| Block creation | `<template>` plus `cloneNode(true)`, then hole paths to handles | The fastest DOM creation (Solid, Svelte 5) |
| Events | One delegated listener for each event type at the root | No listener churn when blocks mount |

### 8.3 Cost per update

| Event | Joy vdom (current) | Block host |
|---|---|---|
| Toggle one item of n | Build n-row tree, diff n rows | 1 handler, holes of that item plus ancestors |
| Text input in a form field | Full view and diff | Holes of the field scope plus ancestors |
| Add an item at the root | Full view and diff | O(n) key compare, O(holes) calls, one block clone |
| Allocation per update | The whole tree | Changed strings only |

These are expected costs from the simulation. Plan step 4 measures them in a browser.

## 9. Options for later

| Option | Gain | Cost |
|---|---|---|
| Direct-style async with JSPI (`body = ctx.fetch!(url)`) | Closer to Shpadoinkle `m (a -> a)` | Re-entrant wasm stacks. Check browser support |
| `from_quote` on a value type, so `text("x")` and `text(\|m\| ...)` share one name | One name for each element part | One more type in the API |
| Compile-time evaluation of `view` | Templates in the data section, no build at start | Depends on the compiler |
| Hydration | No clone on first load after SSR | Adopt by template path |

## 10. Risks

| Risk | Mitigation |
|---|---|
| Compiler crash: a nominal type that refers to a later nominal type with a boxed function inside (nightly 2026-10-06 and 2026-10-11). Repro: `H(s) := [T(Box((s -> Str))), E(List(A(s)))]` then `A(s) := [C(Box((s -> Str)))]`, and a call through `C` | Declare the inner type first. Reported as [roc-lang/roc#12237](https://github.com/roc-lang/roc/issues/12237) |
| Value restriction (new in 2026-10-11): a generic constant is a compile error | Make it a function of `{}` (`package/Cont.roc:25`) |
| Roc ABI changes between nightlies | Regenerate glue (`platform/UPSTREAM.md`). 2026-10-06 and 2026-10-11 give the same file |
| Model captured by mistake | Rule in 6.7. A debug host can check the count |
| `Ctx` reply typing through `focus` and `each` is not compiled yet | Plan step 1 checks it first |
| A wrong `focus_keyed` key | Debug mode: after each refresh, compare with a full refresh |

## 11. Plan

| Step | Work | Done when |
|---|---|---|
| 1 | Package `Html` with the types in 6.2, `Lens`, the combinators, the static backend, the test backend. Add `Ctx` and check reply typing through `focus` and `each` | `roc test` passes the render law on TodoMVC |
| 2 | New platform `shpadoinkle/` with the contract in 8.1. Split shared host code from `platform/host/host.zig` into modules. Write the block host | `apps/calculator` and TodoMVC run. Harness checks the render law after each dispatch |
| 3 | Effects as `Ctx` methods on private hosted functions. Subscription nodes | Joy effect tests ported pass |
| 4 | Benchmark: js-framework-benchmark operations (create 1k, update each 10th, swap, select, remove) on the Joy host and the block host | Numbers in this document |
| 5 | Hydration, then direct-style async | Optional |

## 12. Repository layout

| Path | Content | Status |
|---|---|---|
| `platform/` | Fork of Joy 0.34 (`UPSTREAM.md`). Roc modules in `platform/platform/` | Builds |
| `platform/host/host.zig` | Host ported from Rust to Zig 0.17 (section 13) | 443/443 platform checks pass |
| `platform/host/roc_platform_abi.zig` | ABI from `roc glue` with ZigGlue | Generated |
| `package/` | Shpadoinkle package: `Cont` (Stage 1) | 2 expects |
| `apps/calculator/` | Tutorial calculator on the local platform and package | 5 checks pass |
| `experiments/blocks-sim/` | Block template simulation (section 6) | Runs, 2 expects pass |
| `experiments/platform-sketch/` | Stage 2 contract and `Ctx` (section 7) | Type-checks, no host |
| `experiments/signals-sim/` | Revision 1 slot simulation and the benchmarks in 5.1 | Runs, test passes. Superseded by `blocks-sim` |
| `build.zig` | Host, apps and tests | `zig build test` passes |

## 13. Zig host

The Rust host (`platform/host/rust-reference/host.rs`, kept for porting upstream fixes) is ported section by section to `platform/host/host.zig`.

| Topic | Rust host | Zig host |
|---|---|---|
| ABI file | Hand-written (`roc glue` overflowed its stack then) | Generated by `roc glue` with ZigGlue |
| Layout constants | `offset_of!` on hand-written types | `@offsetOf` with a field-type check (`fieldOff`, `host.zig:46`) |
| Payload field names | Some named by layout order | Named by source position, checked by type |
| Stack canary floor | `top - STACK_SIZE` | Also works when the linker puts the stack first, as the 2026-10-11 linker does (`host.zig:277`) |
| `host.wasm` size | 59,473 bytes | 32,203 bytes |
| TodoMVC app size (`--opt=speed`) | 107,142 bytes | 87,936 bytes |

Verification: the Joy apps built against the Zig host pass all 443 platform harness checks with `-Dopt=speed`, `-Dopt=dev` and `-Dsmall-buffers`. The browser suite (`zig build e2e`, 28 Playwright tests in headless Chromium) passes with `-Dopt=speed`, `-Dopt=dev` and `-Dsmall-buffers`.
