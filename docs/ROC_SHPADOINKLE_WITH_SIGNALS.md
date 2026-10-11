# Roc Shpadoinkle with Signals: Technical Design

Status: design draft, 2026-10-12. Roc nightly `2026-10-09-258ab27`, Joy `0.34.0`, joy-html `0.17.0`.

## 1. Goal

Implement the [Shpadoinkle](https://shpadoinkle.org/concepts) UI model in Roc for the browser:

- The view is a pure function of one model: `view : Model -> Html(Model)`.
- An event handler is a continuation, a state transformer `Model -> Model`. There is no `Msg` type and no `update` function.
- Components compose through lenses (`liftC set get`).

Add signal-style fine-grained reactivity (as in Solid and Svelte 5) without a change to this core.

## 2. Summary

| Decision | Choice |
|---|---|
| Platform | Fork of Joy. Keep its wasm diff engine and `runtime.js`. Replace the app contract and the effect layer |
| App contract | `Model`, `init`, `view` |
| Handler | `Box(Ctx(Model) => (Model -> Model))` |
| Effects | Typed methods on a `Ctx(s)` capability. Internally they call private hosted functions with boxed continuations |
| Reactivity | A lens is a signal. The host records the slot path of each write and re-renders only dirty slots |
| State storage | One uniquely owned `Box(Model)` in the host. Roc updates it in place |
| Server rendering | `Html.render` from joy-html with basic-webserver |

## 3. Background: how Joy connects Roc to JavaScript

```
app.roc (pure)  --roc build --target=wasm32-->  app.wasm = host.wasm + app
   init / update / render / subscriptions          | exports: start, dispatch*, cmd_ptr, effects_ptr, js_alloc
                                                   v
                                     runtime.js (mount)  <-->  DOM / fetch / timers
```

| Layer | Function | Location (Joy fork in `platform/`) |
|---|---|---|
| App contract | `Model`, `Msg`, `init`, `update`, `render`, `subscriptions` | `platform/platform/main.roc:2-7` |
| Boxing | The host keeps the model and each handler as an opaque `Box` | `platform/platform/main.roc:93-115` |
| Droppers | No-op Roc functions that free values the host kept | `platform/platform/main.roc:117-170` |
| Wasm exports | `dispatch*`, command buffer, effect buffer | `platform/platform/main.roc:37-76` |
| Effects | Closed tag union `Effect(msg)`. Each reply is a boxed `X -> Box(msg)` | `platform/platform/Effect.roc:1-80` |
| Diff | The wasm host diffs trees and writes patch ops by pre-order index | `platform/www/runtime.js:1-35`, `:399`; host side `platform/host/host.zig:1345` |
| Event in | A DOM event sends `handler_id` to `exports.dispatch` | `platform/www/runtime.js:922` |
| JS interop | `Port.send` and `Port.listen`, strings only | Joy docs |

## 4. Stage 1: Shpadoinkle as a library on Joy (verified)

The message type is a continuation. This needs no platform change. The package is `package/`, the test app is `apps/calculator/`.

| Shpadoinkle | Roc | Location |
|---|---|---|
| `Continuation m a` | `Cont(a) := [Pure(a -> a), Io(a -> (a, List(Effect(Cont(a)))))]` | `package/Cont.roc:7` |
| `liftC` on a continuation | `Cont.lift` (also maps effect replies) | `package/Cont.roc:38` |
| `liftC` on Html | `Cont.lift_html = Html.map` plus `Cont.lift` | `package/Cont.roc:52` |
| Effectful handler | `Cont.io(...)` with an HTTP reply that is a continuation | `apps/calculator/app.roc:32` |
| Runtime | `update = \|model, msg\| msg.run(model)` | `apps/calculator/app.roc:51`, `package/Cont.roc:29` |

Notes:

- `Cont` must be nominal (`:=`). A recursive alias is a compile error.
- Verified: `apps/calculator/check.mjs` (5 checks, run by `zig build test`), including a reply that arrives after a later state change. Also renders in headless Chrome.

Limits of Stage 1:

| Limit | Cause |
|---|---|
| Closed effect set, no direct JS calls | Joy `Effect` union |
| `Html.map` stops `Html.lazy` from skipping | joy-html `Html.roc:47` |
| Each lift level walks its subtree | joy-html `Html.roc:38` |

## 5. Stage 2: custom platform contract (type-checked, not built)

Sketch: `experiments/platform-sketch/`.

### 5.1 Contract

```roc
requires {
	[Model : model] for init : Model,
	view : Model -> Node(Model)
}
```

Location: `experiments/platform-sketch/platform/main.roc:2-5`.

### 5.2 Handlers

A handler is an effectful closure stored in the tree:

```roc
Node(s) := [Text(Str), Button(Str, Box((Ctx(s) => (s -> s)))), Many(List(Node(s)))]
```

Location: `experiments/platform-sketch/platform/Node.roc:3`.

The host runs a handler through one provided function (`experiments/platform-sketch/platform/main.roc:27`):

```roc
run_handler_for_host! : Box(Model), Box((Ctx.Ctx(Model) => (Model -> Model))) => Box(Model)
```

### 5.3 Effects and the Ctx capability

A hosted function can take a type variable if it is inside a `Box` (Roc langref, "Hosted type modules"):

```roc
get! : Str, Box((Str -> Box((a -> a)))) => {}    # platform/Http.roc:3
```

This alone is not type-safe. The `a` is free at each call, so the reply is not tied to `Model`. Test: a reply that writes `body: 5` into a `Str` field type-checked with no error.

Fix: the hosted function stays private (not in `exposes`). Apps use it only through `Ctx(s)`, and `Node(s)` fixes `s` to `Model`:

```roc
Ctx(s) := [Ctx].{
	get! : Ctx(s), Str, (Str -> (s -> s)) => {}
	get! = |_, url, k| Http.get!(url, Box.box(|body| Box.box(k(body))))
}
```

Location: `experiments/platform-sketch/platform/Ctx.roc:4-5`. With `Ctx`, the same bad reply gives "type mismatch".

App code (`experiments/platform-sketch/app/main.roc:14-19`):

```roc
Node.button("+1", |_| |s| { ..s, count: s.count + 1 }),
Node.button("fetch", |ctx| {
	ctx.get!("/x", |body| |s| { ..s, body })
	|s| { ..s, body: "loading" }
}),
```

### 5.4 Comparison with Joy

| Topic | Joy | Stage 2 platform |
|---|---|---|
| Contract | 6 items | 3 items |
| Handler | `Box(msg)` to `update` | `Box(Ctx(Model) => (Model -> Model))` |
| Async reply | Returns `Msg` | Returns `Model -> Model`, applied to the state at reply time |
| New JS feature | New `Effect` tag, JS case, parser case | One hosted function, one `Ctx` method |
| Testing effects | Match on effect data | Needs a fake or recording `Ctx` |

## 6. Stage 3: signals through lenses

### 6.1 Constraint: in-place mutation needs unique ownership

Roc mutates a value in place when its reference count is 1. Measured: 20,000 updates of a model with a 100,000-element list, `--opt=speed`.

| Case | File | Time |
|---|---|---|
| Unbox, update, rebox | `experiments/signals-sim/bench/unique.roc` | 0.00 s |
| Old model kept alive | `experiments/signals-sim/bench/shared.roc` | 1.88 s |
| Update by boxed closure, called indirectly | `experiments/signals-sim/bench/cont.roc` | 0.00 s |
| Handler closure captures the rendered model | `experiments/signals-sim/bench/capture.roc` | 1.80 s |

Consequences:

| Approach | Problem |
|---|---|
| Skip a slot if `get(old) == get(new)` | Keeps old values, so each update copies |
| Solid-style mutable cells | Replaces the single `Model` and continuations |
| Track writes by lens path | No snapshot, model stays unique. Chosen |

### 6.2 Model

```
handler fires inside slot /todos/k3
   -> host applies Model -> Model to the unique model (in place)
   -> dirty path = /todos/k3
   -> re-render: ancestors re-run, the dirty slot re-runs, clean sibling slots come from cache
```

| Signal concept | Equivalent |
|---|---|
| `createSignal` / `$state` | A field of `Model`, reached through a lens |
| Read tracking | Static. A slot view has type `a -> Node(a)` and cannot read outside `a` |
| Write notification | Slot path of the handler or `Ctx` that made the continuation |
| `createMemo` / `$derived` | Parent views. They re-run when any child path under them is dirty |
| Keyed `<For>` / `{#each}` | One slot for each key. A row change re-renders one row |

### 6.3 Node and focus

```roc
Node(s) := [
	Text(Str),
	Button(Str, Box((s -> s))),
	El(List(Node(s))),
	Focus(Str, Box((s -> Node(s)))),   # slot key, lazy child, gets the CURRENT model
]

focus : Str, (b -> a), (a, b -> b), (a -> Node(a)) -> Node(b)
```

| Part | Location |
|---|---|
| `Node(s)` | `experiments/signals-sim/main.roc:4` |
| `lift` (liftC, maps nested slots) | `experiments/signals-sim/main.roc:13` |
| `focus` | `experiments/signals-sim/main.roc:22` |
| Dirty check: a slot is dirty when its path is a prefix of the dirty path or the reverse | `experiments/signals-sim/main.roc:28`, used at `:40` |

### 6.4 Simulation result

Calculator with two `focus` slots and a sum text at the root:

```
initial: 0 [+] 0 [+] = 0  slot views run: 2
left +:  1 [+] 0 [+] = 1  slot views run: 1
right +: 1 [+] 1 [+] = 2  slot views run: 1
```

`roc test experiments/signals-sim/main.roc` passes. With skipping disabled, the test fails.

### 6.5 Rules

| Rule | Reason | Enforcement |
|---|---|---|
| Handlers do not capture the model | Capture keeps the old model, so each update copies | Convention. The state comes as an argument |
| Slot thunks do not capture model values | Same reason | `Focus` gets the model from the host |
| Lens keys show real overlap | Two keys on the same data would skip a changed slot | Field-path keys. Custom lenses are opaque and dirty the parent |
| Root continuations dirty everything | No lens path | Correct, not optimized |
| Reply after its slot is unmounted | Shpadoinkle applies it anyway | `Ctx` carries the slot path |

### 6.6 Not included

- Leaf-level reactive holes inside a slot. A slot re-runs its view and diffs it.
- Automatic keys. Roc has no macros and cannot compare functions, so keys are explicit.

## 7. Shpadoinkle package mapping

| Package | Roc equivalent | Status |
|---|---|---|
| Core | Stage 2 contract plus combinators | Planned |
| Backends | Host diff engine, fixed | Not needed |
| Static, Disembodied | `Html.render`, `Html.ssr_document` | Available |
| Html | joy-html | Available |
| Lens | Records `{ get, set }` and field-path keys, written by hand | Planned |
| Router | `push_url`, URL-change input, route parser. No type-level routes | Partly |
| Widgets | Roc packages | Planned |
| Console | `Console.log`, `dbg` | Available |
| Streaming | Subscriptions and ports only | Weak |
| Developer tools | `Str.inspect(model)` through a port | Possible |
| Isreal, Template | None | Out of scope |

## 8. Options for later

| Option | Gain | Cost |
|---|---|---|
| Direct-style async with JSPI or Asyncify (`body = ctx.fetch!(url)`) | Closer to Shpadoinkle `m (a -> a)` handlers | Re-entrant wasm stacks. Asyncify makes the wasm larger. Check browser support for JSPI |
| Recording `Ctx` in test builds | Pure tests for effectful handlers | Small |
| Leaf holes (`text_of`) with `Show` and `For` | Finer updates | Changes the authoring model |

## 9. Risks

| Risk | Mitigation |
|---|---|
| Roc ABI changes between nightlies | Regenerate glue (`src/glue/README.md` in the compiler) |
| Host maintenance | Fork Joy and keep its diff, reorder and lazy code |
| Hosted generic functions break type safety | Keep them out of `exposes`. Only `Ctx` calls them |
| Model captured by mistake | Docs. A debug build could warn when the model is not unique at update time |

## 10. Plan

| Step | Work |
|---|---|
| 1 | Fork Joy. Change `requires` to `Model`, `init`, `view`. Store handlers as `Box(Ctx(Model) => (Model -> Model))` |
| 2 | Move Joy effects to `Ctx` methods on private hosted functions. Keep `runtime.js` and its command buffer |
| 3 | Add the `Focus` node, a slot cache keyed by path, and slot-path tags on handlers and `Ctx` |
| 4 | Port the combinators: `lift_c`, `maybe_c`, `pimap`, `either_h`, keyed `each` |
| 5 | Optional: direct-style async |

First check for step 1: call `run_handler_for_host!` (`experiments/platform-sketch/platform/main.roc:27`) from a Zig host through generated glue.

## 11. Repository layout

| Path | Content | Status |
|---|---|---|
| `platform/` | Fork of Joy 0.34 (`UPSTREAM.md`). Roc modules in `platform/platform/` | Builds |
| `platform/host/host.zig` | Host ported from Rust to Zig 0.17 (section 12) | 443/443 platform checks pass |
| `platform/host/roc_platform_abi.zig` | ABI from `roc glue` with ZigGlue | Generated |
| `package/` | Shpadoinkle package: `Cont` (Stage 1) | 2 expects |
| `apps/calculator/` | Tutorial calculator on the local platform and package | 5 checks pass |
| `experiments/platform-sketch/` | Stage 2 platform contract and `Ctx` | Type-checks, no host |
| `experiments/signals-sim/` | Stage 3 reconciler simulation and benchmarks | Runs, test passes |
| `build.zig` | Host, apps and tests | `zig build test` passes |

## 12. Zig host

The Rust host (`platform/host/rust-reference/host.rs`, kept for porting upstream fixes) is ported section by section to `platform/host/host.zig`.

| Topic | Rust host | Zig host |
|---|---|---|
| ABI file | Hand-written (`roc glue` overflowed its stack then) | Generated by `roc glue` with ZigGlue |
| Layout constants | `offset_of!` on hand-written types | `@offsetOf` with a field-type check (`fieldOff`, `host.zig:46`) |
| Payload field names | Some named by layout order | Named by source position, checked by type |
| `host.wasm` size | 59,473 bytes | 32,203 bytes |
| TodoMVC app size (`--opt=speed`) | 107,142 bytes | 87,936 bytes |

Verification: the 37 Joy apps built against the Zig host pass all 443 harness checks with `--opt=speed`, `--opt=dev` and `-Dsmall-buffers`. The browser suite (`zig build e2e`, 28 Playwright tests in headless Chromium) passes with `-Dopt=speed`, `-Dopt=dev` and `-Dsmall-buffers`.
