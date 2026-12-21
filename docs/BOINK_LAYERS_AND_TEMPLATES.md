# Boink: layers and a Svelte-like template language

Status: design, 2026-10-12. Base: commit `12460db`. Companion of `docs/BOINK_SIGNALS.md` (named "signals doc" below).

Update, release 0.0.1 (2026-11-19): step 2 of the plan (8) is done in this form. Layer 1 is the platform `platforms/web/`, layer 2 the package `core/` (modules `View`, `Lift`, `Lens`, `Ctx`, `Await`, `Out`, `Attr`, `TestHost`), layer 3 the package `html/` (namespace `Html`). Each is its own release bundle (`scripts/release.sh`, `CHANGELOG.md`), with release names `boink-signals` (layer 1; `boink-signals-check` with the check host), `boink` (layer 2) and `boink-html` (layer 3). App headers keep the aliases `pf`, `core` and `html`. Code size did not change (sum of 22 apps: -166 bytes). Not done in step 2: the op code table shared by Roc and Zig. Shared state with composables (`focus_shared`, `each_shared`) is in `docs/BOINK_SHARED_STATE.md`. File and line references below are for commit `12460db`, before the split.

## 1. Goal

| Want | Constraint |
|---|---|
| Clear layers with low coupling: block runtime, core, HTML frontend | Roc puts the methods of a type in the module of that type |
| A fourth layer: templates in a Svelte 5-like syntax (`{#if}`, `{#each}`, `{#snippet}`, `class="{a} {b}"`, `bind:value`) | Expressions in the templates are Roc, type-checked by the Roc compiler |
| Plain Roc components (layer 3) and template components (layer 4) in one app | Both give the same core value, so each can embed the other |
| Less code for each new component, as the Svelte 5 runtime gives | Each change is measured (signals doc 7.2: LLVM inlining is not stable) |
| Less code for lenses | The render law and the update rule (signals doc 4.1, 4.6) stay true |

## 2. Summary

| Finding | Evidence | Section |
|---|---|---|
| The view is a top-level constant, so Roc builds it at compile time. Building the template tree costs no code | `dbg` in `view` prints during `roc check`; the app's own source lines are 3 KB of code in TodoMVC | 3.2 |
| The Svelte 5 "runtime" already exists: it is layer 1 (Zig host and `runtime.js`). Templates are data, and `each`, `if`, `switch`, keyed reconcile and refresh are shared host code | `platforms/web/host/` | 5.1 |
| The code for each component is in the typed lifting (layer 2): one `lift` instance and its lambda-set dispatch for each part type | TodoMVC debug build: `Html.roc` 16.1 KB, compiler-generated dispatch and refcount code 27.1 KB, `Lens.roc` 2.8 KB | 5.2 |
| A template compiler can do the lifting in the source it writes: holes and handlers at the root type with the env index. No `Lens`, no `focus`, no `lift` | Hand-written probe `experiments/flat-todomvc/app.roc`: 136,453 bytes against 156,934 (-13 %). It passes the 15 TodoMVC browser tests in check mode | 5.3 |
| A second change halves the cost of each hole: all hole bodies in one `match` function and all handler bodies in another, as Elm's `view` and `update`. A hole holds only its index | `experiments/flat-todomvc/indexed.roc`: 126,753 bytes. A one-line hole costs 262 bytes, not 786. 15 browser tests pass | 5.4 |
| The rest of the gap to Joy (40 KB) is mostly fixed cost, not cost for each component: the run-time template lowering, the host template compiler and reconcile, Zig std instances, and the bench flag in `init!` | Audit by function | 5.4 |
| Lenses as data, or one shared `lift` for all types, are not possible in Roc today | No reflection; no existential types; `Box.unbox` of a function costs 105 KB to 120 KB | 5.5 |
| Layer 4 is a build-time generator (Zig) from `.boink` files to Roc modules. It emits core values directly, not layer 3 calls | | 6 |
| A generator knows which model paths each hole reads and each handler writes. It can infer the quiet mode and, later, give the host a dirty mask for each hole (Svelte 3 `$$dirty` style) | | 6.5, 8 |

## 3. Layers today

### 3.1 Layer map

```
  app.roc (plain Roc)
      |  Html.el, Html.each, Html.focus, Lens.new, Ctx.after!
      v
 +-------------------- package/ (one module tree) ---------------------+
 | L3  HTML frontend   Html.el, class_of, on_click, key_event, tbody    |
 | L2  core            Html(s) node union, Attr(s), Out, Zoom + lift,   |
 |                     Lens, Ctx, Await, TestHost, Html.render (law)    |
 +---------------------------------------------------------------------+
      |  view : Html(Model)   (platform `requires`)
      v
 +-------------------- boink/ ------------------------------------+
 | L1  block runtime   platform/main.roc, Template.roc (lower to ops),  |
 |                     Host.roc (hosted fns), host/*.zig, www/runtime.js|
 +---------------------------------------------------------------------+
```

### 3.2 Real couplings

The layers are clean in idea. In the code, L2 and L3 are one module, and some L1 facts leak up.

| Coupling | Where | Effect |
|---|---|---|
| The core node union and the HTML combinators are one nominal type `Html(s)` with its methods | `packages/html/Html.roc:9` | L2 and L3 cannot be separate modules: Roc puts methods in the module of their type |
| L1 op codes are L3 numbers: hole kinds 11 to 14, handler code `20 + mode` | `packages/core/Attr.roc:12`, `packages/core/Template.roc:31`, `platforms/web/host/compile.zig:55` | A new hole kind changes three files |
| `Ctx.Effect` lists the hosted functions of L1 | `packages/core/Ctx.roc:25` | A new platform effect changes the core |
| The static render (the meaning) is in L3; L1 calls it through the `law` package | `packages/html/Html.roc:557`, `platforms/web/main.roc:108` | |
| `TestHost` is a second copy of the L1 update rule, in Roc | `packages/core/TestHost.roc` (856 lines) | Two implementations of the refresh rules |
| Event data formats of `runtime.js` are parsed in L3 | `key_event` `packages/html/Html.roc:623`, `file_info` `:634` | |
| `Template.lower` (L1) walks the L2 node union | `packages/core/Template.roc:59` | Correct place: L1 consumes L2 |

The view is built at compile time. A `dbg` at the start of the TodoMVC `view` prints during `roc check`, and the source lines of `examples/todomvc_l3/app.roc` are 3,040 bytes of code in a debug build. So the tree of `Html.el` calls is static data, and a layer 4 gains nothing from "templates as strings". Only `switch` branches and `Template.lower` run at run time.

## 4. Target architecture

### 4.1 Five parts

```
         plain Roc component                     template component (.boink)
                 |                                        |
                 v                                        v
   +---------------------------+          +------------------------------+
   | L3  Html: HTML vocabulary |          | L4  boink: template compiler  |
   |  el, class_of, on_click   |          |  (Zig, build time)           |
   +---------------------------+          |  .boink -> Roc module          |
                 |                        +------------------------------+
                 v                                        |
   +---------------------------+                          |
   | L2b  typed lifting        |                          |
   |  Lens, Zoom, focus, each, |                          |
   |  lift (one instance for   |                          |
   |  each part type)          |                          |
   +---------------------------+                          |
                 |                                        |
                 v                                        v
   +------------------------------------------------------------------+
   | L2a  core IR: View(s) node union with root-level holes and the   |
   |      env (Out.Text, Out.Fn, ...), Attr(s), Ctx, Await, Scope(s,a),|
   |      the static render (meaning), TestHost                       |
   +------------------------------------------------------------------+
                 |  view : View(Model)
                 v
   +------------------------------------------------------------------+
   | L1  block runtime: lower to ops, Zig host, runtime.js, effects   |
   +------------------------------------------------------------------+
```

The key point: the L2a IR is the lifted form. All holes and handlers in it already take the root model and the env (signals doc 4.2). L3 reaches it through L2b (`lift`). L4 writes it directly, so L4 apps do not link `lift`, `Zoom` or `Lens`.

### 4.2 Contracts

| Boundary | Contract | Today | Change |
|---|---|---|---|
| L1 and L2a | `view : View(Model)`, `init! : Str, Ctx(Model) => Model`; op codes; `Ctx.Effect` | `Html(Model)` | Rename the IR type; op codes in one table that the Roc side and `compile.zig` share (generated) |
| L2a and L2b | L2b gives `View(s)` values; L2a has no `Lens` | `lift` is in `Html.roc` | Move `Zoom`, `lift`, `lift_attr`, `focus`, `each`, `each_sel` to their own module |
| L2b and L3 | L3 builds `View(a)` at the part type; L2b lifts | one module | `Html` becomes a namespace of functions, as `Out` is today (`Out :: [].{ ... }`) |
| L4 and L2a | Generated code calls L2a constructors and a small helper set (`item_at`, `update_at`, `drop_at`, `take` for `Ctx` handlers) | none | New module `Gen` with these helpers |
| L4 and L3 or L2b | `{@render}` of a plain Roc view, and a plain Roc view that shows a template component | none | `Scope(s, a)` (4.3) |

Roc rules that shape the split:

| Rule | Effect on the design |
|---|---|
| Methods of a type live in its module | The IR type and its constructors (`View.el`) are in L2a. L3 is a namespace `Html :: [].{ el, class_of, ... }` that calls them. Apps keep `Html.el(...)` and write `View(Model)` in types |
| A nominal type that refers to a later nominal type with a boxed function crashes the compiler (roc-lang/roc#12237) | Keep the declare order: `Attr` before `View` |
| Each variant of the IR costs code in each `lift` instance (signals doc 7.2) | Do not add variants for L4. L4 uses the existing ones |

### 4.3 `Scope(s, a)`: the one adapter between L2b, L3 and L4

```roc
## How a part reads and writes its place in the root model. A generated
## component takes one for each bindable prop, in its props record.
Scope(s, a) : {
	get : s, List(U64), U64 -> a,
	over : s, List(U64), U64, (a -> a) -> s,
	modes : U8,
}
```

It is the `Zoom` of signals doc 4.3 without `take!`, `put`, `list`, `drop` and `select`. It is a structural record, not a module: there is no `Scope` constructor. L4 writes one for each `{#each}` item and each bindable prop (`<Child bind:x={p}>`). The env step of a use is a separate parameter of the component (`Child.view(step, props)`), because it is the same for all the binds of one use.

| Embed | How |
|---|---|
| Plain Roc view `Html(a)` in a template | `{@render Foo.view at path}`: the generator emits `Html.focus(lens_of(path), Foo.view)`. One `lift` instance for that part type |
| Template component in plain Roc | `TodoItem.view(0, { todos: { get, over, modes }, ... })`: a `Scope` record for each bindable prop. The component is generic in `s`: one instance for each root type |
| Template component in a template | Direct call with the generated scope |

## 5. Code size: the "Svelte 5 runtime" question

### 5.1 Svelte and Solid

| Framework | Output for each component | Shared runtime |
|---|---|---|
| Svelte 4 | `create`, `mount`, `update`, `destroy` functions for each component | small |
| Svelte 5 | template string, effects that call runtime helpers (`$.template`, `$.each`, `$.set_text`) | larger: signals, blocks, each reconcile |
| Solid | template string (`template()`), `insert` and `effect` calls | `dom-expressions` runtime |

Solid output is close to Svelte 5 output. The Svelte 4 to 5 change is the move of per-component update code into the runtime.

| Svelte 5 part | Boink part |
|---|---|
| Template string, cloned | Template ops, compiled one time by `compile.zig`, cloned by `runtime.js` |
| `$.each`, `$.if`, keyed reconcile | Host: slots, `each` reconcile with LIS, `switch` |
| Signals and effects | Holes, refresh by scope and mode (signals doc 4.6) |
| Effect bodies (component code) | Hole and handler closures |
| None | Typed lifting: `lift`, `lift_attr`, `lift_act_with`, `Ctx.zoom`, lambda-set dispatch, for each part type |

So the runtime part is done. The extra code for each component is the last row. It is the Roc form of the Svelte 4 per-component code: Roc specializes each generic function for each type, and LLVM inlines the lambda-set dispatch at each call site.

### 5.2 Where the Roc code goes

TodoMVC, debug build with the release platform, code by source file (`zig-out/sz/lines.mjs`, local script):

| Source | Bytes | What |
|---|---|---|
| Compiler-generated (`<roc-generated>`) | 27,110 | Lambda-set dispatch, refcount, record and union glue |
| `packages/html/Html.roc` | 16,118 | `lift` (`:538`) 2,829, `lift_attr` (`:513`) 2,119 and their closures |
| `Builtin` | 4,001 | |
| App source | 3,040 | Hole and handler bodies |
| `packages/core/Lens.roc` | 2,831 | `compose`, `read`, `modify` instances |
| `packages/core/Template.roc` | 2,072 | Lowering, box workers |

### 5.3 Probe: lifting done in the source

`experiments/flat-todomvc/app.roc` is TodoMVC as a template compiler would write it. Each `each` gets one getter and one writer. Each hole reads its part through them:

```roc
item : Model, List(U64), U64 -> Todo
item = |m, env, d| m.todos.get(env.get(d) ?? 0) ?? crash "stale each index"

TextOf(|m, env, d| item(m, env, d).title)
On("change", 0, Pure(|m, env, d, v| over(m, env, d, |t| { ..t, done: v == "true" })))
```

| Build (release platform) | `todomvc/app.roc` (L3) | Probe (L4 style) | Delta |
|---|---|---|---|
| `--opt=speed` | 156,934 | 136,453 | -20,481 (-13.1 %) |
| `--opt=size` | 132,011 | 112,030 | -19,981 (-15.1 %) |
| `--opt=speed`, check platform | 194,822 | 175,773 | -19,049 |

| Check | Result |
|---|---|
| 15 TodoMVC browser tests, check mode (render law and promise checks after each update) | 15 pass |
| Same refresh rule | Yes: the host finds the origin from the block of the handler, not from Roc types |
| What keeps "an item reads only its item" true | With L3, the types. With L4, the generator: it does not put outer names in scope in an item (6.4). The check host still finds a broken rule |

The gap to Joy (86,814) falls from 70 KB to about 50 KB. Not measured yet: a `Ctx` handler in an item (`lift_act_with` today; stress pays 50 KB for this arm), jsbench, and a large app with many part types, where the saving grows with each part type.

### 5.4 Audit of the template form against Joy

Two forms of generated code, measured by hand:

| Form | File | speed, release | size, release | One more root hole | 15 TodoMVC browser tests |
|---|---|---|---|---|---|
| L3 today | `examples/todomvc_l3/app.roc` | 156,934 | 132,011 | | pass |
| Flat: one closure for each hole, with its body | `experiments/flat-todomvc/app.roc` | 136,453 | 112,030 | 786 B | pass |
| Indexed: one `texts` match, one `acts` match, a hole is `\|m, env, d\| texts(7, m, env, d)` | `experiments/flat-todomvc/indexed.roc` | 126,753 | 106,140 | 262 B | pass |
| Joy | `reference/joy/examples/todomvc_l3/app.roc` | 86,814 | 81,360 | | |

Why the flat form costs 786 B for a one-line hole: each hole closure is one arm of the lambda set that the host-called box worker dispatches over. LLVM inlines each arm with its own drop of the model and of the call record. In the indexed form the worker has one arm, and the bodies share one function, as in Joy's `render`.

Indexed form against Joy, by function. Debug build with names (`zig-out/sz/group.mjs`, `lines.mjs --fn`, local scripts); the release file is 39,939 bytes larger: code +38,079, data +1,773.

| Part | Indexed | Joy | Delta | Kind | What to do |
|---|---|---|---|---|---|
| Handler bodies (`acts`; Joy `roc_update`) | 13,735 | 7,065 | +6,670 | for each handler | `over(m, env, d, \|t\| ...)` passes a closure in each arm, and each arm rebuilds the `Model` record. The generator can emit the item write inline. To measure |
| Hole bodies (`texts`; Joy `roc_render`, which also builds the tree) | 12,461 | 11,110 | +1,351 | for each hole | Near Joy |
| `Template.lower` and the box workers | 8,281 | none | +8,281 | fixed | Joy has no templates. A top-level constant `Template.lower(view)` did not help: the size is the same byte for byte, so Roc keeps it at run time. The generator can emit the op list directly. To measure |
| `init!` | 3,464 | 199 | +3,265 | app | The bench flag (`U64.from_str` and a fold that makes N todos). Joy's TodoMVC has none. Not a framework cost |
| Other app code (refcount helpers, `left`, `add_key`) | about 6,800 | about 6,700 | 0 | | |
| Roc builtins | 29,013 | 24,815 | +4,198 | fixed | `List.drop_at` 1.4 KB (destroy), number parse for the bench flag about 1 KB, larger `list_concat`. The boxy runtime (10.8 KB) is in both |
| Block host | 20,127 | 13,982 | +6,145 | fixed | Template compiler (`compile.zig`, 5.3 KB), keyed reconcile, refresh. This is the "runtime" that makes updates fast (signals doc 7.3) |
| hostlib and Zig std | 10,264 | 4,829 | +5,435 | fixed | Generic `ArrayList` instances, `intern`, `eqlBytes`, `reply_http`, `render_static`. Can be trimmed: one list type, no `render_static` in release |
| Data section | 15,644 | 13,871 | +1,773 | | More layouts in the boxy sidecar |

| Summary | Bytes |
|---|---|
| Gap, indexed form to Joy | 39,939 |
| Not framework: the bench flag in `init!` and its parse | about 4,300 |
| Fixed: lowering, host runtime, Zig std, builtins | about 22,000 |
| For each handler and hole | about 8,000 in TodoMVC |
| Data | 1,773 |

So with the indexed form, TodoMVC is about 35 KB over Joy if the bench flag is not counted. Most of that does not grow with the app. The part that grows is the handler arms, which is the next thing to measure.

### 5.5 Lens code: options

| Option | Result | Status |
|---|---|---|
| L4 lifts in the source (5.3) | No `Lens`, `Zoom` or `lift` in L4 apps | Measured: -20 KB TodoMVC |
| L3 `Scope` style: `each_at(scope, keys, item)`, `text_at(scope, f)` at the root type | Plain Roc users get the same code as L4, by hand | To measure. Same shape as the probe |
| Read-only `focus` is not needed: `text_of(\|m\| m.a.b.title)` | No zoom instance for a part that has no handler | Advice for L3; L4 does it always |
| One `Ctx.zoom` for each item type, not `lift_act_with` | L4 emits the reply at the root type with the env (the host gives the env at reply time). No `take!` and `put` closures in each zoom | To measure with a `Ctx` handler in an item |
| Lenses as data (field paths) that the host follows | The host does not know app record layouts or their refcounts. Roc has no reflection | Rejected |
| One shared `lift` for all part types, with boxes | Needs existential types. `Box.unbox` of a function in Roc costs 105 KB to 120 KB (signals doc 7.2) | Rejected |
| Template strings in place of `Html.el` calls | The view is already static data (3.2) | Rejected: no gain |
| A per-scope cache of the part (one `get` for all holes of a block) | Speed, not size. Needs the host to keep a typed part | Rejected for now |

## 6. Layer 4: the template language

### 6.1 Form of a component

One `.boink` file is one Roc type module. The `<script>` block is Roc code. The markup is the view.

```html
<script lang="roc" model="Model">
Todo : { id : Str, title : Str, done : Bool, editing : Bool, draft : Str }
Model : { todos : List(Todo), draft : Str, filter : Str, next_id : U64 }

visible : Str, Todo -> Bool
visible = |f, t| f == "all" or (f == "active") == !t.done
</script>

<section class="todoapp">
	<input class="new-todo" placeholder="What needs to be done?"
		bind:value={draft} onkeydown|shape={|e| model = add_key(e, model)} />
	<ul class="todo-list">
		{#key filter as f}
			{#each todos as todo (todo.id)}
				{#if visible(f, todo)}
					<li class="{todo.done ? "completed"} {todo.editing ? "editing"}">
						<input class="toggle" type="checkbox" bind:checked={todo.done} />
						<label ondblclick={|_| todo = start_edit(todo)}>{todo.title}</label>
						<button class="destroy" onclick={|_| drop(todo)}></button>
					</li>
				{/if}
			{/each}
		{/key}
	</ul>
	<span class="todo-count"><strong>{left(model)}</strong> items left</span>
</section>
```

### 6.2 Syntax and what it gives

| Template | Core value (L2a) | Note |
|---|---|---|
| `<tag a="x">` | `El`, `Static` | `table` gets `tbody` as `Html.el` does |
| `{expr}` | `TextOf(\|m, env, d\| expr)` | |
| `class="a {b} {c ? "x"}"` | one `Hole(11, "class", ...)` that joins the parts | `c ? "x"` is template sugar for `if c "x" else ""` |
| `style:color={c}` | `Hole(14, "color", ...)` | The host joins styles |
| `checked={e}` on a boolean attribute | `Hole(13, ...)` | Boolean attributes from a fixed list |
| `bind:value={path}` | `Hole(12, "value", ...)` and an `input` handler `path = event` | The write is quiet when the path holds no list an `each` shows (6.5) |
| `bind:checked={path}` | `Hole(13, "checked", ...)` and a `change` handler `path = event == "true"` | |
| `onclick={\|_\| stmt}` | `On("click", mode, Pure(...))` | Statements in 6.5 |
| `onclick={\|_, ctx\| stmt with ctx}` (a name with `!` in the statement) | `On("click", mode, With(...))`; `ctx` is in scope | Replies at the root type with the env |
| `{#if c}...{:else if c2}...{:else}...{/if}` | One branch: `Show`. More: `Switch` on "0", "1", "2" | |
| `{#each xs as x (key)}` | `Each`, with a generated getter and writer for `xs` | `xs` must be a path. `{#each xs as x, i (key)}`: `i` is `env[d + k]` |
| `{#each xs as x (key) selected={path}}` | `EachSel`; `selected` is a Bool in the item; `onclick={\|_\| select}` | Extension of Svelte |
| `{:else}` in `each` | `Show` of the empty case after the `Each` | |
| `{#key e as k}...{/key}` | `Switch(e, \|k\| ...)`; `k` is a constant in the branch, so items can read it | `as k` is an extension |
| `{#snippet row(p)}...{/snippet}`, `{@render row(path)}` | A Roc function `Scope(s, a) -> View(s)` | One instance for each root type |
| `<Child bind:x={path} label="x" />` | `Child.view(step, { x: scope_of(path), label: ... })` | Bindable props are paths (`Binds`); other props are values (`Props`) |
| `{@render Foo.view at path}` | `Html.focus(lens_of(path), Foo.view)` | Embeds plain Roc (4.3) |
| `<boink:window onkeydown={\|_\| ...} />`, `<boink:every ms={1000} ontick={\|_\| ...} />`, `<boink:port name="x" ...>` | `Sub(...)` | As `<svelte:window>` |
| `{@const x = e}` | A `let` in each hole after it in the block. It stands only in a block (`{#if}`, `{#each}`, `{#await}` part, `{#key}`, `{#snippet}`, `{:case}` body, the content of a component use); elsewhere it is the error CONST PLACE | |
| `{#await t}...{:then v}...{:catch e}...{/await}` | `Await(key, pending, start)` (`View.await`) | Added in step AW3 (2026-11-27). Rules: `docs/TEMPLATES_DESIGN.md` 4.3 |
| `{@html e}` | Not in version 1 | Needs a raw HTML hole in L1 |

### 6.3 How a hole is written

The generator does not change the user's expression. It puts the names the expression uses in `let` lines above it, so a Roc type error shows the user's text. All holes of a module go in one `texts` function and all handlers in one `acts` function (5.4). The tree holds only indexes:

```roc
texts : U64, Model, List(U64), U64 -> Str
texts = |i, m, env, d|
	match i {
		# todo.boink:14:26
		13 => {
			todo = todos_item(m, env, d)
			todo.title
		}
		...
	}

TextOf(|m, env, d| texts(13, m, env, d))
```

A hole with another result type (the keys of an `each`) gets its own match function.

| Name kind | Source of the value |
|---|---|
| Field of the scope type (`draft`) | `m.draft`. The field list comes from the `model` type in `<script>` (a record type: only field names are parsed) |
| `{#each}` item (`todo`) | `todos_item(m, env, d + k)`, `k` is the static `each` depth |
| `{#each}` index (`i`) | `env.get(d + k)` |
| `{#key ... as k}` | Branch argument (constant) |
| `model` | The whole scope value |
| Other names | Not changed: top-level Roc names from `<script>` and imports |

A name from the `<script>` that has the same name as a model field is an error, because Roc does not allow shadowing. The generator gives the message, not the Roc compiler.

### 6.4 Scope rule (the update rule)

The host refreshes only the item of a write in an item (signals doc 4.6). That is sound only when an item reads only its item. L3 makes it true with types. L4 makes it true with names:

| In an `{#each}` body | Allowed |
|---|---|
| The item, its index, names of outer `{#each}` items around it | Yes |
| `{#key ... as k}` constants | Yes |
| `selected` of an `each ... selected=` | Yes |
| A field of an outer scope (`filter`) | No. Error: "`filter` is outside the item. Use `{#key filter as f}`, or `selected=`" |

### 6.5 Handlers and the write mode

A handler is one or more statements, split by `;`:

| Statement | Code | Mode |
|---|---|---|
| `path = e` | `over(path, \|last\| e)`: the last name of the path is the old value in `e` and is unique, so `todos = todos.append(t)` writes in place | inferred |
| `drop(x)`, `x` an item name | remove item `x` from its list | item: list write |
| `select` | `Select` | quiet |
| `model = e` | whole scope write | full |
| `f!(ctx, ...)` | effect | `With` handler |

Mode inference. The generator knows the paths each keys hole reads (from its expression, conservative: a call with `model` reads what the `<script>` function reads of it, and all when boink cannot follow the function):

| Written path | Mode |
|---|---|
| Not read by any keys hole and not under an `each` list | quiet (`2`), as `on_at` |
| Under the item of the `each` around the handler | item write (`0` at the item origin) |
| Other | full (`0` at the root) |
| `onclick\|shape={\|_\| ...}` | shape (`4`): a promise, as `on_shape` |

The check host verifies the quiet and shape promises (signals doc 4.7), so a wrong inference shows as a broken promise line in the browser tests.

### 6.6 The tool

| Choice | Reason |
|---|---|
| `boink`, a program run by `build.zig` before `roc build`. Zig or Roc: both are possible | Zig: no other platform to fetch, and `compile.zig` has the HTML rules. Roc (on basic-cli): the project's own language, and fast enough, because it is compiled native code and a template is a few KB. Roc cannot generate Roc source inside the app build (no macros), so a Roc parser is a separate command, not a library the app calls |
| Output: `Foo.roc` next to `Foo.boink`, in `.gitignore` | Roc checks it as normal code |
| Parsers: an HTML tokenizer (subset), the block syntax, a Roc expression scanner (balanced `()[]{}`, strings with `${}`, names not after `.`) | No full Roc parser |
| A `# file.boink:line:col` comment above each generated hole; `boink check` maps Roc error locations back | Errors name the template line |

Rejected for version 1:

| Option | Why not |
|---|---|
| Parse the template in Roc at compile time: `import "todo.boink" as src : Str`, `view = Tpl.parse(src, bindings)` | Roc runs it at build time, so it is legal and no tool is needed. But expressions can only be names in a Roc table of bindings, and the parts still go through `lift`: no size gain |
| Parse at run time, in the host | Same limit on expressions, and the parser ships in each app |
| Generate L3 calls (`Html.el`, `Html.each`) | Simple, but keeps `lift` and loses the 5.3 saving |

## 7. Plain Roc and templates together

| Case | Works by |
|---|---|
| App root in a template, some parts in plain Roc | `{@render Foo.view at path}` (one `lift` instance) |
| App root in plain Roc, a template component in it | `Child.view(0, { x: { get, over, modes }, ... })` |
| A template and a plain view of the same part type | Same `View(s)` type, same host |
| Tests | `TestHost` takes a `View(s)`; generated and plain views use the same expects |
| Static render, hydration | Same: the meaning is on `View(s)` |

## 8. Plan

Each step ends with `zig build test`, `zig build e2e-web` and a size table for TodoMVC, jsbench, stress and the sum of all apps.

| Step | Work | Gate |
|---|---|---|
| 1 | Measure more probes by hand: jsbench and stress in the indexed style (5.4), with a `Ctx` handler in an item; inline item writes in `acts`; the op list emitted directly in place of `Template.lower` | Saving on each app; no app larger |
| 2 | Split the package: `View` (IR, constructors, render), `Lift` (L2b), `Html` namespace (L3). Op code table shared by Roc and Zig | Sizes equal within 0.5 KB; apps change only `Html(Model)` to `View(Model)` |
| 3 | `Scope(s, a)` and the `Gen` helpers; L3 `each_at` and `text_at` | Probe 5.3 rewritten with them, same size |
| 4 | `boink` version 1: elements, text, attributes, `class` join, `{#if}`, `{#each}`, `{#key}`, `bind:`, handlers with mode inference, error mapping | TodoMVC as `.boink` passes its 15 browser tests; size within 1 KB of the indexed probe |
| 5 | Snippets, components, `each ... selected=`, subscriptions, `Ctx` handlers | jsbench as `.boink`; `jsbench_l3_test` hole counts equal |
| 6 | Dirty masks: each hole gets the paths it reads, each handler the paths it writes; the host skips a hole with no common path (Svelte 3 `$$dirty`) | Needs a new op field (glue change); hole counts in TodoMVC fall for root writes |

## 9. Risks and open questions

| Risk | Note |
|---|---|
| Generated code is not "the user's code" for tools | No language server for `.boink`. Error mapping covers `roc check` only |
| The probe measures one app | Step 1 measures more; the saving can be smaller in an app with few part types |
| A path only form for `{#each xs}` | A filtered list (`todos.keep_if(...)`) cannot be an `each` source: the env index must point into the model list. Use `{#if}` in the item, or a future `each` with an index map |
| Mode inference is conservative | A call with `model` makes the write full; the user can state `\|shape` |
| Component instances for each root type | A component used under three root types is three copies. Svelte has no such cost |
| Roc syntax changes between nightlies | The expression scanner knows little Roc on purpose: brackets, strings, names |
