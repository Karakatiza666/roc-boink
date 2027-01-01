# boink: the template compiler (layer 4)

Status: M1, M2 and M3 implemented, 2026-11-21 (`zig/boink/`, boink 0.2.0). Base: commit `a6fc814` and the working tree of that day. Companion of `docs/BOINK_LAYERS_AND_TEMPLATES.md` ("layers doc"); where the two differ, this document wins. App: `examples/todomvc/` (`TodoMvc.boink`, `app.roc`). Golden: `tests/boink/todomvc/TodoMvc.roc` and `TodoMvc.roc.map`, the output of boink for that template, checked byte for byte by `zig build boink-test`. Section 11 lists what changed from design pass 1 while implementing; sections 4.6 and 11.1 cover M2 (components, snippets, `{@render}`, `select=`, `Ctx` handlers), 4.7 and 11.2 cover M3 (`Ctx` handlers in items, subscriptions, tasks).

## 1. Is a generator the best approach?

Yes. The table lists every route to Svelte-like templates with Roc expressions that the current compiler allows.

| Route | Svelte syntax (`{todo.title}`, `{#each todos as todo}`) | Roc expressions, checked by Roc | Code size | Verdict |
|---|---|---|---|---|
| Parse at run time (host or Roc) | yes | no: names from a table only | parser in each app | rejected (layers doc 6.6) |
| `from_quote` (as roc-pg) | yes | no: `from_quote` sees types, not code. A name cannot become a closure | L3 | rejected |
| `from_interpolation` (`${T(\|m\| m.title)}`), checked 2026-11-21 | no: one tag and one lambda for each hole; all holes of a literal have one type, so no item scope in the literal | yes | L3 (lift) | good as an L3 helper, not Svelte |
| Generator to L3 calls (`Html.el`, `Html.each`) | yes | yes | L3: 142,028 | rejected: keeps `lift` |
| Generator to the core IR, flat (one closure for each hole) | yes | yes | -13 % (layers doc 5.3) | superseded |
| **Generator to the core IR, indexed** (one `match` for holes, one for handlers) | yes | yes | golden: 120,791 (-15 %) | **chosen** |

Why nothing better exists today:

| Roc fact | Effect |
|---|---|
| No macros, no compiler plugins | Text can become code only before the Roc build |
| Literal hooks (`from_quote`, `from_interpolation`) run at compile time but return data | They can check markup, not write closures |
| Each generic function is copied for each type; `Box.unbox` of a function in Roc costs 105 KB to 120 KB (signals doc 7.2) | The shared runtime stays in Zig; generated code must not be generic |

What would change the verdict: a Roc macro or plugin interface, or interpolation values with one type for each hole. Neither is planned upstream as far as we know.

## 2. Changes against the layers doc, section 6

| Item | Layers doc | Now | Why |
|---|---|---|---|
| Tool language | Zig or Roc | Zig, in `zig/boink/` | `build.zig` runs it with no other platform; the HTML rules (void elements, `tbody`) and nesting rules are in Zig already; Roc nightlies change the syntax that a Roc-written tool would also have to track |
| An item reads an outer field (`filter` in a todo) | error | allowed: the `each` becomes `EachBy(1, ...)`, whose set in its op names the outer fields its items read or write, and the places outside the item that they read or write (its own list by name, an item around it, another path of its root field; EL1, 5.5); a write of them refreshes all items (no fingerprint since C2, boink 0.14.1) | It is the `each_with` rule (shared state doc, changes table), already in the host and the check host. Templates read as in Svelte |
| `class="{c ? "x"}"` sugar | template sugar | removed; `class:x={c}` (the Svelte directive) | Expressions stay verbatim Roc; sugar would need a rewrite of the user's text |
| Text holes | `Str` only | any type with `to_str` (`boink_str`) | Svelte prints numbers; `Str.to_str` exists, so one rule covers both |
| `<script>` | one block | `<script>`: top level, private but for the names that boink knows (4.1). `<script public>`: your own exports, inside the module's type. Template code reads a function or value of either block by its name: `{left(model)}`, `{total}`. boink writes `T.left` for a public one (`T` is the module name, `TodoMvc` for `TodoMvc.boink`), because in Roc the items of the type block are not in scope at the top level. It does the same in the `<script>` text and in its `expect`s, and writes a line `Todo : T.Todo` for each type of `<script public>`. A name in both blocks is NAME CLASH | A type alias can be exported under its own name (`Model : Model` in the type's block), a function cannot (duplicate definition), so a known definition moves into the block |
| Hole code | `let` lines, then the expression | each expression is one block with its own `let` lines (prelude) | Roc has no shadowing: two statements of one handler, or a condition and a write, may use the same name |
| Write mode | quiet or full, `\|shape` by hand | full or shape, inferred (5.6); shape for a write `xs = xs.op(...)` with `op` in a fixed list. No quiet mode since boink 0.14.0: the read and write sets say what a write wakes | Clear completed, add, sort need no annotation |
| Same hole twice (`{#if !todos.is_empty()}` two times) | two holes | one hole index | Same text in the same scope, same value |
| Handlers | statements split by `;` | also `if c { ... } else { ... }` | TodoMVC: "Enter on an empty edit deletes" |

## 3. Golden and measurements

`tests/boink/todomvc/TodoMvc.roc` is what boink writes for `examples/todomvc/TodoMvc.boink`. It began as a hand-written golden (design pass 1); boink now emits it, with the changes of section 11. It is the indexed probe of the layers doc (5.4) in module form, with the rules of this document.

| Build (release platform, `--opt=speed`) | Bytes |
|---|---|
| `examples/todomvc_l3/app.roc` (L3) | 142,028 |
| `experiments/flat-todomvc/indexed.roc` (hand probe) | 119,033 |
| hand-written golden of design pass 1 | 120,791 |
| `examples/todomvc/app.roc`, generated by boink | 120,915 (124 B over the hand-written golden, within the 0.5 KB gate of section 8) |

| Check | Result |
|---|---|
| `roc check` | no errors; a typo in a hole is reported at the copied user text (`TodoMvc.roc:127:16`, which maps to `TodoMvc.boink:65:87`) |
| 15 TodoMVC browser tests, check host (render law, broken promises) | 14 pass; no broken promise and no render law failure in any of them. 1 hole-count assertion differs (3.1) |

| jsbench (release platform, `--opt=speed`) | Bytes |
|---|---|
| `examples/jsbench_l3/app.roc` (L3) | 80,389 |
| `examples/jsbench/app.roc`, generated by boink (M2) | 81,635 (1,246 B, 1.5 %, over L3) |
| `examples/stress_l3/app.roc` (L3) | 178,817 |
| `examples/stress/app.roc`, generated by boink (M3) | 142,763 (20 % under L3) |

After the rename to Boink (2026-11-24, docs/BOINK_RENAME.md R3) a template app is larger only by the length change of its strings (a `boink:` message is 1 byte longer than before, a `.boink` file name 2 bytes; the code section does not change). Measured on the check platform, `--opt=speed`: todomvc +10 B, jsbench +6 B, stress +22 B, parts +28 B, outer +5 B (alignment of the data section takes some of the string bytes). The numbers above are of the old names.

The stress sizes were measured with the working tree of 2026-11-21 11:46, which held uncommitted `Lift.roc` and `Html.roc` work of another session; both builds use the same packages.

This misses the size gate of section 8 (never larger than L3). The cause is not measured yet. One candidate: the template writes its six buttons out, and L3 builds them with one function (`action`); a snippet does not help, because boink expands snippets in place (4.6). (Removing five buttons gives 75,308 bytes, but that also drops the functions they call, so it does not isolate the trees.) Plan, M4 size work: measure the parts, then try a snippet with static arguments emitted as a function, and the op list (layers doc 5.4).

The golden is 1.7 KB over the probe. Known differences: the probe remounts the list on a filter change (`Switch` on the filter, no `Show` in the "all" branch); the golden keeps the items and shows each by `visible(filter, todo)` under an `EachBy` fingerprint, so each item has one more hole. `boink_str` has one instance for each type it prints. Open question Q6.

### 3.1 Browser tests

Run: `zig build e2e-templates` (`scripts/boink-e2e.sh`): it builds `examples/todomvc` with the check host into `build/boink-<opt>/todomvc.wasm`, serves it under `/todomvc/`, and runs `examples/todomvc_l3/tests/*_test.roc` one at a time with `TODOMVC_ADD_CALLS=17`.

Parts (CI2, 2026-11-28; CI2b, 2026-12-06): the suite takes more than the 600 s cap of one job, so `scripts/boink-e2e.sh` reads the env `BOINK_E2E_PART`. Part 1 builds `examples/todomvc` and runs the TodoMVC specs and `examples/todomvc_l3/tests/key_calls_test.roc`; parts 2 to 4 build the other 16 template apps and run their 16 tests under `tests/e2e/`, 5, 4 and 7 a part (the table `APPS` of the script; the 16 in one part took up to 498 s under load). Each part builds only its apps. With no `BOINK_E2E_PART` the script runs all parts. The build steps are `zig build e2e-templates-1` to `e2e-templates-4`; `e2e-templates` runs all tests as one job and can go past the cap. Run the parts one at a time: they use the same port.

Run of 2026-11-21, hand-written golden (design pass 1):

| Test | Result |
|---|---|
| `add_trimming`, `clear_completed`, `destroy`, `edit_blur`, `edit_cancel`, `edit_empty_deletes`, `edit`, `empty_state`, `filters_interaction`, `filters`, `toggle_all_mixed`, `toggle_all_reflects`, `toggle_all`, `toggle` | pass. Each ends with `TodoPage.close!`, which fails on a broken promise: the inferred quiet writes (draft, filter links), the inferred shape write (clear completed), `\|shape` on add, and the `EachBy` fingerprint on `filter` all hold |
| `add` | fails on `AddShouldSkipKeptTodos("17")`: the test wants 16 hole calls for an add (11 root holes, the keys hole, 4 holes of the new todo). The golden calls 17: the new todo has a fifth hole, the `{#if visible(filter, todo)}` flag. The kept todo is not visited, so the shape write works. The count is a property of the template, not a bug |

For M1 the `.boink` app got its own expected count: `add_test.roc` reads `TODOMVC_ADD_CALLS` (default 16), and `scripts/boink-e2e.sh` sets 17.

Run of 2026-11-21, generated by boink: 15 of 15 pass (`add` with `TODOMVC_ADD_CALLS=17`), no broken promise, no render law failure.

Since boink 0.5.0 the template lists `todos.keep_if(|t| visible(filter, t))`, a derived index list (5.12), in place of the `{#if visible(filter, todo)}` in each item: an add calls 15 holes (10 root holes, the keys hole, the 4 holes of the new todo; no flag, and the each has no watched hole), and `scripts/boink-e2e.sh` sets `TODOMVC_ADD_CALLS=15`.

M3 adds `examples/stress` (`Stress.boink`), run with `tests/e2e/stress_l3_test.roc`, unchanged: 400 random clicks and port messages with the render law and the promise check after each, then add and remove cycles with effects, tasks and subscriptions in the items, whose live blocks, subscriptions, heap bytes and tasks must not grow. Run of 2026-11-21: pass. The test checks no values of the replies, so a Playwright probe checked them once by hand: `slow` adds 100 to its row, `nap` 3, `fx` 1039 (1000 for the quote, 7 for the debounce, 32 for the digest), a port message adds a ping to every row, and a `slow` reply after `rev` goes to the moved row; no render law failure, no broken promise.

M2 adds `examples/jsbench` (`Bench.boink`, the rows as `{#each rows as row (row.id) select={selected}}`), built as `build/boink-<opt>/jsbench.wasm` and run with `tests/e2e/jsbench_l3_test.roc`, unchanged. Run of 2026-11-21: pass, with the hole counts of the L3 app: select 7 calls and 2 DOM ops, swap 2 and 2, append 3002 calls, render law after each step.

## 4. The language, version 1

### 4.1 File

`Foo.boink` gives the type module `Foo.roc` next to it.

```html
<script lang="roc">
  # Roc copied to the top level of Foo.roc. Imports go here. Known names move into the type block.
  # The model type is the alias named by `model=` (default `Model`).
</script>

<script public lang="roc">
  # Public Roc, copied into `Foo :: [].{ ... }` with one more tab.
</script>

<!-- markup: the view -->
```

| Part | Rule |
|---|---|
| Model type | The record alias `Model` (or `<script lang="roc" model="Name">`) in `<script>`. boink reads its field names and the type text of each field (for `List(T)` item types) |
| Public names | The names that boink reads from outside the file (the table below), everything in `<script public>`, and `view : View(Model)`. A known value of the `<script>` moves into the type block, with its annotation and the comments above it. All other aliases, constants and functions of the `<script>` are private |
| Known names | By the role of the file, one list in `zig/boink/src/known.zig`: app template `init!` and `Model` (or the `model=` name); component `Props` and `Binds`; page `init`, `guard`, `screen`, `Model`; root layout `init`, `guard`, `tabs`, `Model`; other layout `init`, `guard`, `Model`. A known type in `<script public>` is an error. A known name in another role is private; NEAR NAME when nothing uses it ([SCRIPT_MODULE_DESIGN.md](SCRIPT_MODULE_DESIGN.md) 3) |
| App root | Stays plain Roc: `app.roc` imports `Foo` and sets `Model : Foo.Model`, `init!`, `view = Foo.view` (golden `app.roc`) |
| Component | `<script lang="roc" component>`: `Binds` (optional record alias) its bindable props, the parts of the root model it reads and writes, and `Props` (optional record alias) its value props. Exports `view = boink_view` with `boink_view = \|boink_step, boink_props\| ...` (4.6) |

### 4.2 Markup

| Construct | Rule |
|---|---|
| Elements | Lower-case HTML and SVG names. `<x />` closes any element; void elements (`input`, `br`, `img`, ...) need no close |
| Attributes | `a="text"`, `a=text`, `a={e}`, `a="text {e} text"`, bare `a` (boolean) |
| Text | Static text and `{e}`. Whitespace as JSX: white space with a newline at the start or the end of a text is layout and goes (so a text of only such white space goes); other runs of white space become one space (`<b>a</b> <i>b</i>` keeps its space); `<pre>` and `<textarea>` keep it all |
| Entities | `&amp; &lt; &gt; &quot; &#39; &nbsp;` and numeric ones are decoded in static text; `View.text` escapes again on render |
| Comments | `<!-- -->` go |
| `table` | `View.el` adds `tbody` (as `Html.el`) |

### 4.3 Blocks and directives

Directives (`prefix:arg|mod`): the parser knows only this grammar; the meaning of each prefix comes from the frontend schema (docs/BOINK_SCHEMA.md). gen knows three directive forms and no directive name (docs/BOINK_SCHEMA.md 16):

| Form | Directives (HTML schema) | Lowering | Schema data |
|---|---|---|---|
| `hole` | `class:`, `style:` | one hole: kind `hole`, attribute `name`, Roc expression `value`; with `join`, one hole for all parts of that attribute name on the element | `hole`, `name`, `value`, `join` |
| `static` | `transition:`, `in:`, `out:`, `animate:` (core) | a Roc call that gives a `Static` | `call`, `arg`, `module`, `mods`, `place` |
| `bind` (built in) | `bind:` | a hole and a handler; the path is read and written | the `bind` table: `name`, `tag`, `hole`, `value`, `event`, `decode` |

`on<event>` is not a directive: it is the built-in handler grammar.

| Template | Core value | Version |
|---|---|---|
| `{e}` | `TextOf(hole)`, hole `boink_str(e)` | 1 |
| `a="x {e} y"` | `Hole(11, "a", ...)`, the parts joined | 1 |
| `href`, `src`, `action`, `formaction`, `data`, `xlink:href` | the attribute as the rows above; a `javascript:` URL is refused on the web and in the static render, from the model or written in the template: the attribute is absent (`View.refuses`, [RECIPES.md](RECIPES.md) "XSS") | 0 or 1 |
| `class="a b" class:c={e}` | one `Hole(11, "class", boink_join([...]))`; each `class:c={e}` is the part `if (e) "c" else ""` (the `value` of the `class` entry, `join = true`); `Static` when nothing is dynamic | 1 |
| `style:color={e}` | `Hole(14, "color", ...)` | 1 |
| `transition:css`, `in:css\|global`, `out:css={opts}` (core schema, `static` form) | the call the schema entry names: `Anim.intro(Anim.css({}).global())`, a `Static`; in the op list `boink_static_spec(...)`, the same op as the L3 form. The value is a constant: it reads no name of the template (docs/BOINK_SCHEMA.md 12) | D3 |
| `checked={e}`, `disabled={e}`, other boolean attributes (fixed list) | `Hole(13, ...)`, `boink_flag(e)` | 1 |
| `bind:value={p}` | `Hole(12, "value", boink_str(p))` and an `input` handler that writes the event data to `p` (HTML `bind` table) | 1 |
| `bind:checked={p}` | `Hole(13, "checked", boink_flag(p))` and a `change` handler that writes `data == "true"` to `p` (HTML `bind` table: `decode = {ev} == "true"`) | 1 |
| `onclick={\|e\| stmts}`, any `on<event>` | `On(event, mode, Pure(...))` (5.6); the parameter `e` (or `_`) is required (4.5, boink 0.15.0) | 1 |
| `onsl-change={\|e\| stmts}` on html (CE1) | a custom element event: `On("sl-change", ...)`, as any `on<event>`. The rules are in "Custom element events" below | 1 |
| `onclick\|shape`, `\|full` | the mode as stated (a promise; the check host checks it). `\|quiet` is an error since boink 0.14.0 ("QUIET IS GONE"; a warning in 0.13.0) | 1 |
| `onclick\|prevent`, `onclick\|stop` (JF4) | mode bit 32 (prevent default) and 64 (stop propagation) of the `On`, op `n` bits 4 and 8; with one mode word in any order (`onclick\|shape\|prevent\|stop`). A target whose schema `handler_mods` does not list the modifier refuses it with MODIFIER (docs/BOINK_SCHEMA.md 23) | 1 |
| `{#if c}...{:else if c2}...{:else}...{/if}` | one branch: `Show`; more: `Switch` on "0", "1", ... with one key hole | 1 |
| `{#each src as (a, b), i (key)}`, `{#each src as { f, g: h, .. } (key)}` | tuple and record patterns, and a `src` that is any value with `iter` (5.12a): the same ops, read-only items, `i` the `with_index` index | 2 (done) |
| `{#each p as x (key)}` | `Each(keys, item)`, or `EachBy(1, keys, "", item)` when items use outer fields or watch a place outside their item (EL1, 5.5; the watched hole is `""` since boink 0.14.1, C2). The key is required in version 1, but in a stateless recursive snippet (RENDER_VALUE_DESIGN 12), whose `{#each}` is a `List.map` of a view value | 1 |
| `{#each p as x, i (key)}` | `i` is `env.get(d + depth) ?? 0`. The key must not read `i` (`(i)`, `(i.to_str())`, `(x.n + i)`): boink error `EACH KEY` at the use, which names the fix, a key by a field of the item (`(x.id)`). Why: a key by index follows the place, not the item, so it gives the identity of an each with no key, and the keys hole maps the items only (`.map(\|x\| key)`), so `i` is not bound there (until this rule, roc's `boxy_lowering` crashed on it with no message) | 2 (done) |
| `{#each p as x (key) select={f}}` | `EachBy(0, keys, f, item)` (L3 `each_sel`): in the item, `selected` is `key == f`, and the statement `select` writes `f = key` with mode 3. Items may read only the item, its index and `selected`: a select refreshes only the old and the new selected item. An item that reads an outer field, or reads or writes a place outside its item (EL1, 5.5), is the error SELECT | 2 (done) |
| `{#each p as x (key) lazy}` | a lazy list (5.13): only the rows in view of the scroll box are mounted, and the host owns the window. The options after the key (`select=`, `lazy` or `lazy={{...}}`, `onrange={handler}`) are in any order, each at most once. `p` may end in `.keep_if(f)`: the places count the kept items. Schema entry: docs/BOINK_SCHEMA.md 22 | WN2 (boink), WN3 to WN6 (the hosts) |
| `{#each ...}{:else}...{/each}` | `Show` of the empty case after the list | 1 |
| `{#key e}...{/key}` | `Switch(1, e, \|_\| ...)` (`View.remount`): remount on change, one template for every key (op 6 with `n` 1; E8 of the signals doc 8.1) | 1 |
| `{#key e as k}` | `k` is a constant for `e` in the block (a prelude line `k = e`); no fingerprint, since the block remounts when `e` changes | 2 (done) |
| `{@const x = e}` | a prelude line in each later expression of the block. It stands only in a block: an `{#if}` or `{#each}` body or its `{:else}`, an `{#await}` part, a `{#key}` body, a `{#snippet}` body, a `{:case}` body, or the content of a component use. An element is no block. At the root, or in an element outside a block, it is the error `CONST PLACE`, which points to a script function (`total : Model -> U64`, `{total(model)}`, 5.12). All of them are reported at once | 1 |
| `<Child bind:x={p} label="x" />` | `Child.view(step, { x: boink_bind_N_x, label: boink_prop_N_label })`: a structural `Scope` record for each bind (4.6) | 2 (done) |
| `<Child bind:x={p}>content</Child>`, `{#snippet name(a)}` in a use, `{@render name(x)}` and `{#render name(x)}{:else}fallback{/render}` in a component | component children (JF7, 4.6 "Children"): the content of a use is the slot `children`, a `{#snippet}` in a use is the slot of that name, and the component renders a slot where it stands. `Child.view(step, props, { children: [...], name: ... })` in the view, and a slot record of op lists in the template ops | JF7 (done) |
| `{#snippet name(a, b)}...{/snippet}`, `{@render name(x, y)}`, a typed parameter `name(a : T)` | expanded in place: an argument that is a path is an alias (reads and writes go to the path), any other is a constant (4.6). A typed parameter is checked against each argument at each render (TS1 to TS7) | 2 (done) |
| `{#snippet node(n : Tree)}` that renders `node` (or a cycle of snippets that render each other), `{@render node(x)}` | With no state: a Roc function with no state and the declared parameter types; the first render from outside the cycle is the value form (4.6a) (RS1 to RS5). With a handler, a write, `bind:` or a component use: a recursive part with state (4.6b, REC1 to REC12) | 0.0.7; 0.0.8 |
| `<C bind:node={k} depth={d + 1} />` in `C.boink` (a component that uses itself) | A recursive part with state (4.6b, REC2 to REC4, REC11): one body for all levels, the site is the one use in an `{#each}` over a list of the node. Its own module is not imported | 0.0.8 |
| `<D ... />` in `C.boink` and `<C ... />` in `D.boink` (components that use each other) | The error COMPONENT CYCLE: the files and the uses are named, and the hint says to put the components in one file as snippets (D9) | 0.0.8 |
| `{@render Mod.view}`, `{@render Mod.view at p}` | the L3 view as it is, or `Lift.focus(Lens.new(...), Mod.view)` on the root field path `p`. At the root of an app template, not in an item or a component. With no `at` in a component or an item, it is the value form (R4, 4.6a) | 2 (done) |
| `{@render e}`, `{@render e key={k}}` (R4, 4.6a) | The value form: a `View({})` built from the template's values, placed where an element can stand. Refreshed when a name it reads changes (PV1 to PV12) | 0.0.7 |
| `onclick={\|_, ctx\| ctx.after!(...); flash = "x"}` (a `Ctx` parameter, or an effect statement) at the root | `On(..., With(...))` through `boink_acts_with!`; the `Ctx` parameter reads `boink_ctx` | 2 (done) |
| the same in an item | the handler is at the root type; its `Ctx` parameter is `Ctx.zoom(boink_ctx, boink_zoom_K, d)`, so replies and tasks write the item, found with the env at reply time | 3 (done) |
| `<boink:port name="p" on={\|e\| ...} />`, `<boink:every ms="1000" ...>`, `<boink:window event="resize" ...>`, `<boink:media feature="..." ...>`, `<boink:frame ...>` | `Sub(kind, arg, On(event, mode, ...))` (4.7) | 3 (done; `frame`: A9) |
| `<boink:effect at={p} run={t} />`, `<boink:effect do={f} />` (docs/EFFECT_DESIGN.md) | a task node: `Sub("task", "name ", With(...))`, under one `Switch(2, key, ...)` when the effect reads something or has a `key`. Before step X2: `<boink:task>` | 3 (done) |
| `ctx.at(hits, busy, start: (busy, error)).run!(\|io, w\| t)`, `.latest!(k, \|io, w\| t)` | a task with writers (4.8): `boink_ctx.run!(boink_at_N(\|io, w\| t))`, writer tokens in the op | X2 (done) |
| `ctx.at(p).debounce!(k, ms, f)` | a write of one path or one group after a delay (4.8): `boink_ctx.latest!(k, boink_at_N(Writer.late(ms, f)))` | done |
| A load line in the script, `x = c.at(k).from(f)`, and its mounts `{@load x}`, `{#await x}` (docs/LOAD_DESIGN.md 2 and 5) | The load is a function of the generated module. A mount is `Switch(2, marker, \|_\| Sub("task", ">c load", ...))`, whose task runs `Writer.load(key, f)` on `ctx.top()`. `{#await x}` is a mount and a `{#match}` on the state, with `{#key}` around the settled part. L3: `View.load` | done |
| `{#await t}...{:then v}...{:catch e}...{/await}` | an await block (rules after this table): the view node `Await(key, pending, start)` (the L3 node of `View.await`, docs/BOINK_TASK_WRITES.md 4.4) and op 17 (`AWAIT`) in the op list: `i` is the key hole, `j` the await number, `b` the key read set, then the specs of the pending part. `t` is a task `\|io\| ...` of type `Io({}) => Try(v, [Canceled, ..e])`. The text before `{:then}` is the pending part. Each part may be empty or left out (then nothing shows). `{:catch}` without a name binds nothing | AW3 (done) |
| `{#await t then v}...{/await}` | the short form: no pending part, the body is the `{:then}` part. A `{:then}` in it is an error | AW3 (done) |
| `{#await t}` with no `key=` (the default key) | the key hole is `Str.inspect` of the field and `model` names that `t` reads (`Str.inspect((a, b))` for two names, `""` for none). Its read set is those names, so a write of one of them starts a new task, and a write of another field calls no key hole. A task that reads an item's index (`at!(i, io)`) has `i` in its key, whose read set is the index path (`rows#`, IX1): when its row shifts (a drop self before it, an edit report, a reorder) the key changes and the task starts again, with the new index (`examples/index`). A name the task reads through a snippet argument that is a path is that path (`{#snippet s(q)}{#await \|io\| f(q, io)}` with `{@render s(draft)}` reads `draft`), also when another snippet passes it on, and in a component (a state field); a `{@const}` or an argument that is not a path is the names its code reads (AK1) | AW3 (done) |
| `{#await t key={e}}`, `{#await t then v key={e}}` | the key hole is `e`, a `Str`; its read set is the names of `e` (retry: `key={"${id}/${retry}"}`). `key=` comes after the task (after `then v` in the short form) | AW3 (done) |
| `{#await t delay={ms}}`, with `key=` before or after | the key hole is `View.delay_key(ms, key)`: byte 4, `ms` in decimal, byte 4, the key (`compile.DELAY_MARK`). `ms` is a `U64`, a literal or an expression of the model read at each start; its names join the key's read set. A host with the delayed await reads the delay at each start and compares only the key; a host without it reads the whole text as the key, so the await works without delay. L3: `View.await_delayed(ms, key, task!, pending, then, catch)` | RT14 (done) |
| Errors of `{#await}` | `AWAIT` (parse: no task, `key=` without `{...}`, not closed or empty, `delay=` without `{...}`, empty, a literal that is no `U64` (negative, a fraction, a string), a second `key=` or `delay=`, a part other than `{:then}` and `{:catch}`, a part twice, `{:then}` after `{:catch}`, `{:then}` in the short form); `AWAIT TASK` (a guard: the task reads a handler name. No template reaches it: a handler name is not in scope in markup. An item task compiles in a part since AW9.2 and on DVUI since AW9.3, and a prop in a component since AW6.3 (html) and AW6.3d (DVUI), so `AWAIT TASK` has no error golden); `AWAIT TARGET` (a schema with `awaits` false; no target of boink has it since macOS M10); `NAME CLASH` (a part value with the name of a field or a template name); `AWAIT EACH` (in an `{#each}` over a part value: a write to the item, `drop`, `bind:`, `select=`, a handler with a `Ctx` parameter, a component's `state=` of the item; AW6.4). Each has an error golden `tests/boink/err_await_*`, except `AWAIT TARGET` (a unit test in `gen.zig`) and `AWAIT TASK` | AW3 (done) |
| `{#match e}{:case P}...{:case Q if c}...{/match}` | the `Switch` of `{#if}` (op 6) on "0", "1", ...: the key hole is a Roc `match` on `e` that gives the number of the case that matches (rules after the await rules). `P` is a Roc pattern; a guard follows a top-level `if` | JF5 (done) |
| A payload name (`title` in `{:case Loaded(title, n)}`) | a constant of its case, in its guard and body: a hole reads it through a function of the case that reads `e` again. A name bound directly as a tag argument of a match on a model path is writable: its label is the tag path (`st.Loaded.0`), and its write puts the new value into the tag when the case is the same | JF5 (done) |
| Errors of `{#match}` | `MATCH` (parse: no value, content before the first `{:case}`, a part other than `{:case}`, no pattern, `if` with no condition, no case), `MATCH ELSE` (`{:else}`: write `{:case _}`), `MATCH WRITE` (a write of a read-only payload name), `MATCH EACH` (a handler with a `Ctx` parameter in an item of an `{#each}` over a payload), `NAME CLASH`. Roc checks the patterns: a missing tag and a redundant case are Roc's reports, at the `{#match}` and at the `{:case}`. Each has an error golden `tests/boink/err_match_*` | JF5 (done) |
| `{@html e}` | needs a raw HTML hole in the host | later |

The rules of an `{#await}` block, as built (docs/BOINK_TASK_WRITES.md, [AW1 result](BOINK_TASK_WRITES.md#aw1-result-the-await-block-in-core-and-the-web-platform), [AW2 result](BOINK_TASK_WRITES.md#aw2-result-the-await-block-in-the-engine-and-the-hosts), [AW2c result](BOINK_TASK_WRITES.md#aw2c-result-settled-parts-kept-by-shape), [AW3 result](BOINK_TASK_WRITES.md#aw3-result-await-in-boink)). Example: `examples/search` (search with an error and a retry); test: `tests/e2e/search_test.roc`.

| Rule | What happens |
|---|---|
| Start | At mount, the host mounts the pending part and starts the task. The pending block owns the task. The task of a template reads its inputs when it starts (decision D3): the start gets the model, the env and the depth of the host's call (`View.Await`, AW9.1), and the task binds the model names it reads and, in an `{#each}` item, the item, its index or `selected` from them (AW6.2; in a `{:then}` or `{:catch}` part too, AW9.2; on DVUI too, AW9.3). With `key=`, the inputs are those of the last key change |
| Write set | None. The task gets `Io({})` (`Io.effects`): it cannot write the model, and its start and its end wake no hole |
| Same key | A write to a name of the key's read set calls the key hole. When the key is the same, the part stays and its task runs on |
| New key | The host frees the part. This cancels the old task and its `io.run!` children. Then the host mounts the pending part again and starts a new task (as Svelte, docs/BOINK_TASK_WRITES.md Q6) |
| Other cancels | A hidden `{#if}` branch, a removed `{#each}` item and any other free of the pending block cancel its task |
| Delay (`delay={ms}`, RT14) | In the first `ms` after a start the await shows what it showed before: nothing on its first mount, the part it showed on a restart (a search as you type keeps its old results). The pending block exists from the start and owns the task, but it is dormant: no nodes, out of the slot. A settle in that time frees it and mounts the part in place of what shows. Else the host's timer fills the pending block in at `ms`, in place of what showed, and the pending part stays at least `ms`: a settle in that time waits for a second timer. A new key or a free of the await cancels the dormant task as any other; a canceled task shows nothing of its own. The app start gets the delay too. A server render and the hydration of its page show the pending part at once: runtime.js gives `start` the fact that it hydrates (`Engine.HYDRATE`), and native hosts never hydrate. The render law skips the span of an await that shows nothing. The engine's timer (`H.delayTimer`, `Engine.delayFire`) is on the web (a TIMER effect with the engine's reply), Blitz, DVUI and macOS. Every host has it, also for an app with no delay (perf/feature-costs.tsv has the bytes) |
| Canceled task | A canceled task settles nothing, whatever its result. A task that ignores the `Canceled` answer of its wait and ends `Ok` still calls `Host.settle!`; the host's task layer drops it (docs/BOINK_TASK_WRITES.md "TC3 result") |
| Settle | The task ends with `Ok(v)` or `Err(e)`. The platform lowers the `{:then}` or `{:catch}` part from its view (`Template.settled_await`; desktop `Template.settled_await_checked`) and calls `Host.settle!` (`roc_settle`). The host frees the pending block and mounts the part. The settle calls only the holes of the part, and no hole outside the block |
| Kept parts | The engine keeps the template of a settled part by its shape (op codes and static texts). A second settle of one shape compiles nothing. A part with a handler, a list, a switch, a subscription, a derive or a nested await compiles at each settle |
| Stale settle | Cancellation is the guard, not the render law. The render law cannot see a stale settle (docs/BOINK_TASK_WRITES.md AW0.3). As a second check, the host drops a settle whose block is not the live pending part of an await, and the check host reports a broken promise |
| Render law | The static render shows the pending part. The check host compares a settled block with the render of its part (op 0 of the settled table, docs/BOINK_TASK_WRITES.md Q5) |
| Sets of a settled part | boink writes the labels into the view of each part (AW5, docs/BOINK_TASK_WRITES.md "AW5 result"). The part root is in the label scope `/@part`: no field write changes `@part`, so a hole that reads only part values is not called by a write. Each direct text hole has its own scope with its read set (`/count`); the attribute holes of one element share one scope, the union of their sets. A handler states its write labels (`click /retry`), and a handler that writes all states `/`. An element with a `Ctx` handler is in the root scope, so the replies and tasks of that handler write all. The labels are absolute. The holes of an L3 `Html.await` part read all, unless the app puts a `Lift.scope` in the part |
| Retry | Read a counter in the task (`search!(query, retry, io)`) or in `key=`. A handler in `{:catch}` increments it: `onclick={\|_\| retry = retry + 1}` |
| An `{#each}` over a part value | `{:then hits}...{#each hits as h (h.id)}...{/each}` (AW6.4, docs/BOINK_TASK_WRITES.md "AW6.4 result"). The list is read-only: its root is the part value (a parameter of the part's tables), and the item accessor reads it by the item's env index. The value is constant in its part, so the keys hole and the holes that read only the item read nothing a write changes (the scope `/@part`); a hole that also reads a field is in that field's scope. A handler in the item may read the item and write model fields. An inner each over a list in the item works the same way |
| Texts in a part | The text of a hole in a `{:then}` or `{:catch}` part is the method call `e.to_str()` (`(e).to_str()` when `e` is not a lower-case name or field path), not `boink_str(e)` (AW10, docs/BOINK_TASK_WRITES.md "AW10 result"). The tables of a part have no annotation, and `roc check` loses the `to_str` constraint of a `boink_str` call on an item field when the same table reads another field of the item: holes that read two fields of an item (`{h.name}` and `{h.id}`, or `{h.name}` and `h.id == picked`) gave "missing method to_str" before AW10 |
| Nested awaits | A part can hold an await. Its task can read the outer value; the outer value is not in its default key, since a new outer value mounts the part again |
| Dev mode | A markup edit of a template with an await swaps with no build (level 2, 12.1; AW3b), and the await keeps its task. An edit that adds an await number not in the running build gives a build |
| `boink explain` | A `hole` row for the key of each await (`{#await} key (the model names the task reads)  reads id`, or `{#await} key=`), with its read set. An await key inside a part has its read set too (AW5). A `scope` row for each part root (`/@part`), and for each element of a part whose attribute holes share one scope |

| Limit | Now | Plan row |
|---|---|---|
| An await in a component | html (AW6.3): the task, its start, the parts and their tables take `boink_step, boink_props`; the task may read the state and the props, and the default key has both (`Str.inspect((q, label))`); each use has its own start (`boink_await_K(boink_step, boink_props)`). A component's part has no `/@part` root: it is bounded under the use's write base (LC1b), so its root is in its await's scope; its nodes have relative scopes, and a node that reads only part values has `/@part` (AW14b); its handlers are masked by the `modes` of the binds they write. DVUI (AW6.3d): the same start, task and parts in the component's view, with the same relative scopes (AW14b); golden `tests/boink/target_dvui_await_comp`, example `examples/dvui/cards`. The error `AWAIT COMPONENT` is gone | AW6 |
| A task that reads an `{#each}` item, its index or `selected` | Done on html (AW6.2 and AW9.2, docs/BOINK_TASK_WRITES.md "AW6.2 result" and "AW9.2 result"): the task binds the item at its start from the call, the default key has the item paths the task reads (`Str.inspect(row.q)`), a removed item cancels its task. In a `{:then}` or `{:catch}` part too (AW9.2): the platform lowers the part, and the part's start binds the items around the await (`examples/rows`, a nested `{#await}` in each row's part). The template's `view` starts the same tasks (a test host, `Template.lower`). On DVUI too (AW9.3, docs/BOINK_TASK_WRITES.md "AW9.3 result", golden `tests/boink/target_dvui_await_item`). In a view (DVUI, and a part view on html) the label scope of an item task's default key is the paths its task reads (`/rows.q`), not the list around it, so a write of another field of the item (`rows[].n`) does not call the key hole. The other holes of an item read their bound paths alone (AW13, docs/BOINK_TASK_WRITES.md "AW13 result"), on DVUI and on the op list (html, macOS): `{row.n}` reads `rows.n`, so a write of `rows[].q` does not call it; a whole item reads the list (`rows`). A hole of a `{:then}` or `{:catch}` part in an item is in the scope of what it reads (AW12, docs/BOINK_TASK_WRITES.md "AW12 result"): `/@part` for a hole that reads only part values, `/rows.n` for `{row.n}`, the index path (`/rows#`, IX1) for the index, the list (`/rows`) for the whole item | AW6.2, AW9.2, AW9.3, AW12 (done) |
| DVUI templates | Done (AW6.1a): the view has `Await` in a scope of its key's read set, and each part view has the AW5 labels (docs/dvui/TEMPLATES.md, golden `tests/boink/target_dvui_await`). An item task compiles on DVUI since AW9.3 (golden `tests/boink/target_dvui_await_item`, script `items.txt`) | AW6.1 (done); AW6.1b: a DVUI example app; AW9.3 (done) |
| macOS | Done (step M10): `platforms/macos/main.roc` gives `ops` a settle, and the engine adapter starts the task. Item tasks and awaits in components work as on the op list (example `examples/macos/search`) | AW6 (done) |
| An `{#each}` over a part value | Done (AW6.4): a read-only list. A write to the item, `drop`, `bind:`, `select=` and a handler with a `Ctx` parameter in the item are the error `AWAIT EACH`: write a model field, or keep the list in the model | AW6.4 (done) |
| A Roc gap in type inference (AW10) | `roc check` (nightly 2026-11-15) gives "missing method to_str" for this shape: a function with no annotation takes a record, gives one field to a function with a `where` clause (`fmt(h.name)`, `fmt : a -> Str where [a.to_str : a -> Str]`) and reads another field (`h.id == picked`); a lambda in a second function with no annotation calls it, and that function also reads a field of the record. The tables of a part have this shape. boink avoids it in the code it writes (the method call of "Texts in a part"). In a hole of a part that calls a generic function of your `<script>` on an item field, and in your own Roc code of that shape, use one of these: an annotation with the item type on your function (`label : Hit -> Str`); the method in place of the generic function (`h.name.to_str()`); a typed helper that takes the whole item (`is_picked : Hit, U64 -> Bool`, then `{#if is_picked(h, picked)}`). A typed helper on the field (`same(h.id, picked)`) and `Str.inspect(h.id)` do not help. Repro (no boink): `.tmp/aw10/repro/Repro.roc`; nothing is filed upstream | AW10 (boink part done; the Roc gap is open) |
| Number literals in a component (F4) | A number literal in a component takes the type of the state field that it meets: `n = n + 1`, `n = 0`, `if n > 5 { n = 0 }`, `xs = xs.drop_first(1)`, `r.n = r.n + 1` in an `{#each}` item, `{n + 1}`. Each table of a component that reads the scope states the type of the scope (`boink_acts : _, { get : _, _, _ -> Model, over : _, _, _, (Model -> Model) -> _, step : _, modes : _ }, ... -> _`), so Roc knows the type of the state in the table (golden `tests/boink/comp_literals`). A literal that meets no value with a type is a `Dec`, as in all Roc code. Write its type when you need a different one: `1.U64` | - |
| An `Html.await` in a plain view (`{@render V.view at f}`) | Done (AW11, docs/BOINK_TASK_WRITES.md "AW11 result"): boink lowers the plain view at run time with `Template.lower_settle` and the settle of the template's `ops`, so its await settles (`examples/plain_await`). Before, `Template.lower` gave it a settle that does nothing, and the pending part stayed | AW11 (done) |

The rules of a `{#match}` block, as built (JF5). Example: `examples/match` (1000 rows in a `Loaded` case); test: `tests/e2e/match_test.roc`; spec: `tests/spec/specs/match.scm` (web, Blitz, DVUI, macOS).

| Rule | What happens |
|---|---|
| Case change | A write that changes the case calls the key hole. The host frees the old case and mounts the new one |
| Same case | A write that keeps the case mounts nothing. A hole of the case calls only when the labels of its reads change: `{title}` reads `st.Loaded.0` |
| A stale case | Each read of a payload checks the case. A handler of a case that runs after its case is gone (a queued event) does nothing |
| Payload writes | A handler, `bind:` and an item of an `{#each}` over a payload write into the tag, with the label of the tag path. A write to another case's payload does nothing |
| Read-only names | A name in an or-pattern, an `as` name, a name in a record or list pattern, and every name of a match on an expression or on `model` itself is read-only (`MATCH WRITE`, with the reason) |
| An `{#each}` over a payload | It keeps its keys and the stored mark: a write to one item (`st.Loaded.1[].done`) calls the holes of that item and no key hole. A handler of its items has no `Ctx` parameter (version 1, `MATCH EACH`) |
| Targets | html (web, Blitz), DVUI (golden `tests/boink/target_dvui_match`) and macOS (golden `tests/boink/target_macos_match`) |
| Tools | `boink explain` gives the key hole (`{#match}  reads st`) and the tag paths that each hole reads and each handler writes (`reads st.Loaded.0`); the language server completes `#match` and `:case`, and its hover gives the type of a payload that is a whole argument of the top-level tag, from the union of the match value |

### 4.4 Names in expressions

Expressions are Roc, copied without change. boink only decides which names to bind before them.

| Name | Bound to | Where |
|---|---|---|
| A field of the model (`draft`) | `m.draft` | anywhere |
| An `{#each}` item (`todo`) | `boink_item_K(boink_m, boink_env, boink_d + 0)` | its body |
| `model` | `boink_m`, the whole model | anywhere; a hole that uses it reads everything; as an argument of a `<script>` function it reads what the function reads (5.5) |
| The handler's parameter (`e` of `onclick={\|e\| ...}`) | the event data (`Str`; a subscription gives its own type, 4.7) | the handler's statements |
| The handler's `Ctx` parameter (`ctx` of `onclick={\|_, ctx\| ...}`, any name) | the `Ctx(Model)` at the root; in an item the `Ctx` of the item (`Ctx(Item)`, replies `Item -> Item`) of the innermost `{#each}` | the handler's statements |
| The index of an `{#each}` (`i`) | `env.get(d + depth) ?? 0` | its body |
| `selected` | `boink_sel_K(boink_m, boink_env, boink_d)`: the item's key equals the `select=` field | the body of an `{#each ... select=}` |
| `{@const}` names, `{#key e as k}` | its expression | later in its block |
| `{:then v}`, `{:catch e}`, `{#await t then v}` | the value of the task, or its error: a parameter of the part's function, constant in the part. The task of an await nested in the part can read it; it is not in that await's default key, since a new value mounts the part again | the part, and the awaits nested in it |
| A snippet parameter | its argument: a path is an alias, any other expression a constant. A typed parameter has its declared type (TS5) | the snippet body; the body sees no other template names (lexical scope) |
| A parameter of a recursive snippet (RS2) | the argument of the Roc function's call: always a constant, since a cycle has no writes | the body of the function; the body sees no other template names |
| In a component: a bind `x` of `Binds` | `(boink_props.x.get)(boink_m, boink_env, boink_d)` | anywhere |
| In a component: a field of `Props` | `(boink_props.f)(boink_m, boink_env, boink_d)` | anywhere; props are read only |
| Any other name | not bound: a `<script>` name, an import, a lambda parameter | |

| Rule | Error |
|---|---|
| A prop named `model`, or one that starts with `boink_` (PM1) | boink error `NAME CLASH` at the prop in `Props`: in a component this is a name of the generated code, so a hole that read `model` read the state, not the prop, and Roc gave type errors in the generated code |
| A `<script>` name equal to a model field, a prop, a template name (item, index, constant, key, snippet parameter, handler parameter) or the reserved name `model` | boink error with both places. Roc reports a lambda parameter that shadows a top-level name as a warning (`duplicate definition`, checked 2026-11-21), and app builds fail on warnings; the reserved name is the template's own name for the model, and the other names of the generated code start with `boink_` (GN1) |
| A handler parameter (the event's or the `Ctx`'s) equal to a model field, a prop, a reserved name or a template name in scope (`{#each todos as todo ...}` and `onclick={\|todo\| ...}`) | boink error `NAME CLASH` at the parameter, with the other place where boink knows it (the field in `<script>`, the template name). A `<script>` name: the error of the row above. `_` binds nothing and never clashes |
| `m`, `env`, `d` or `ev` (in a component also `scope`, `props`) read where nothing binds it (`{m.count}`): no field, `<script>` name or template name, and no Roc binder in the hole or handler (no lambda, `=`, `=>`, `for` or multi-line string) | boink error `RESERVED NAME`, which names the model `model` and the field (`count`, or `model.count`). Bound by anything, these are the user's names like any other (golden `tests/boink/gen_names`, spec `tests/spec/specs/gen_names.scm`) |
| Any other name read where nothing binds it (`{xyz.draft}`, `{scope.draft}` in a root template), in the same code with no Roc binder: not a field, `model`, a template name, a `<script>` definition, a value of an import (`import X exposing [a]`, `import "f" as a : Str`), `view`, `ops`, `init!`, or a handler's `drop` and `select` | boink error `NOT IN SCOPE` at the name, which names the field when `.f` follows (UB1). Roc has no other lower-case name in scope, and Roc (nightly 2026-11-15) crashed on such a name in the generated code (SIGSEGV in boxy_lowering) instead of giving an error. In code with a Roc binder boink does not check: its scan of binders could miss one, so an unbound name there is Roc's error (a lambda in a hole gave Roc's "Nothing is named", 2026-12-02) |
| A `<script public>` item or a known value read by its bare name (`{cup_name(cup)}`, `{total}`) | boink writes `T.cup_name` in place of the name (DS4, PU0), in a hole, an attribute, a key, an `{#each}` source, a `{@const}`, a prop value, an `{#await}` task and a handler body (a punned `{ n: 1, total }` becomes `{ n: 1, total: T.total }`). A `<script>` name of the same spelling is the one read |
| A Roc binder (a lambda parameter, a pattern, a local) with the name of a `<script public>` item that the same code also uses (`{left(model) + xs.map(\|left\| left).len()}`) | Permitted: the free use is `T.left`, the binder is Roc's |
| Names starting with `boink_` | reserved for generated code: a field, a `<script>` name, a template name, a snippet parameter, or a name in a hole or handler that starts with it is boink error `NAME CLASH` |
| An `{#each}` source that is not a path (`todos.sort_with(...)`, a call of a script function, a range) | iterated (5.12a): `List.from_iter((SRC).iter())`, read-only. A List path with `.keep_if(f)` is a derived index list (5.12), and keeps its items writable |
| `{left}` or `title={left}`, where `left` is a function of `<script>`, and `{T.left}` or a bare `{left}` for one of `<script public>` | boink error `FUNCTION HOLE`: "`left` is a function of the script: call it, `{left(model)}`." A component prop (`<C f={left} />`) and a handler value stay legal |

### 4.5 Handler statements

Since boink 0.16.0 (step R1, `docs/BOINK_HANDLER_BODIES.md` 3) a handler body is a Roc block. Roc parses all its control flow; boink rewrites only the leaves, the forms that Roc does not have.

```
handler := "|" param ["," ctx] "|" body  # every on<event>={...} and on={...}; not bind:
param   := name | "_"           # name binds the event data in the body; _ binds nothing
ctx     := name                 # binds the handler's Ctx in the body: the handler has a Ctx
body    := a Roc block body: statements on lines, or split by ";" on one line
leaf    := path "=" expr        # write; inside expr the root name of the path is the old value
         | "model" "=" expr     # whole model
         | "drop" "(" item ")"  # remove an {#each} item
         | "select"             # in an {#each ... select=} item: select it (alone, mode 3)
path    := name ("." field)*    # name: a model field, an {#each} item, a snippet path, or model
```

| Rule | Detail |
|---|---|
| Roc forms | Every Roc statement as Roc writes it: `if`/`else if`/`else` (no `else` needed), `match` with guards and patterns, `for`, `while`, a local `x = e`, `var $x`, `dbg`, `expect`, an effect call. Types, exhaustiveness and guards are Roc's, reported at the user's text through the line map |
| Where a leaf stands | At the start of a statement, in the body or in a statement group: the braces of `if`, `else`, a `match` branch body, `for`, `while`, a bare block. A local whose name is a template name is a write; any other name is a Roc local |
| Statement starts | The first token of the body or of a statement group, a token after `;`, the first token after `=>`, and a token on a new line, unless it continues the line above: a line that starts with a binary operator, `.`, `->`, `\|>`, `else`, `and`, `or` or a closer, or a line after one that ends with an operator, `=` or an opener |
| Statement group | A `{` in a statement, not on the right of `=` or after a lambda's parameters, that is not a record (`{ ..r`, `{ a:`, `{ a,`). So `if pos == { x: 0, y: 0 } { ... }` needs no parentheses (before 0.16.0: `if (x == { a: 1 }) { ... }`) |
| Not a leaf | A write inside `(`, `[`, a lambda, or an expression block on the right of `=`: boink error `WRITE`. Use `for x in xs { ... }` for a loop |
| `match` | A branch that writes has its body in braces: `"m" => { memory = 0 }`. Without them, boink error `MATCH BRANCH` with the rewrite |
| Roc binders | A `match` pattern name, a `for` pattern name, a lambda parameter, a local in an expression block: Roc's names, never substituted. Such a name equal to a model field, a prop, a template name, the handler's parameters or a reserved name is boink error `NAME CLASH` |
| `return` | Boink error `RETURN`: the act ends with the model |
| Effects | A `name!` call anywhere in the body (also in one `match` branch or a loop) makes the handler a `Ctx` handler. A call of a `Ctx` method needs the `Ctx` parameter (`\|_, ctx\| ctx.log!("x")`) |
| `;` | A statement break, as a new line (Roc has no `;`) |
| Public names | A bare name of `<script public>`, or a known value, is written `T.name`, also in a record pun (`{ total }` becomes `{ total: T.total }`), as in a hole (4.4) |

Each leaf runs where Roc runs it: in a loop, once per iteration; in a branch, only when the branch runs. A statement reads the fields that the leaves before it wrote (5.8). Roc's `Str` patterns cost about 850 B more than the same branches written as `==` guards (`docs/BOINK_HANDLER_BODIES.md` 8.2); prefer guards for a long key table where size matters.

The parameter (boink 0.15.0, user decision 2026-11-26) has the shape of a Roc lambda parameter, but the body stays a statement body, not an expression: `onkeydown={|e| if e.key == "Enter" { rows = rows.append(row(next)) }}`, `onclick={|_| count = count + 1}`. Before 0.15.0 the event data had the implicit reserved name `event`. The parameter of `onkeydown` and `onkeyup` is an `Html.KeyEvent` (`key`, `code`, `mods`, `repeat`; the schema's `.event_values`, docs/BOINK_SCHEMA.md 25); the parameter of every other element event is the event text, a `Str`.

| Rule | Detail |
|---|---|
| Where | Every handler attribute: `on<event>={...}` with or without a mode modifier (`onkeydown\|shape={\|e\| ...}`), and `on={...}` of a `<boink:...>` subscription. Not `bind:` (boink makes its handler), not a static directive, not another `{...}` |
| The parameter | One lower-case name or `_`, between two bars, spaces allowed (`{ \| e \| ...}`), then optionally a comma and the `Ctx` parameter (4.5.1). The body is the text after the second bar |
| No parameter | Boink error `HANDLER PARAMETER` at the attribute, with the start rewritten: `` `onclick` needs a parameter before its statements: write `onclick={\|_\| count = count + 1}`. `` The hint gives `\|event\|` when the body reads `event`, so the body stays as it is |
| Three parameters, a pattern | Boink error `HANDLER PARAMETER` at the first bar: a handler has the event's parameter, a name or `_`, and optionally its `Ctx` parameter, a name |
| Scope | The name is bound only in the statements of its handler, as the other names of 4.4. It must not shadow a name (4.4, `NAME CLASH`). A Roc keyword is `HANDLER PARAMETER`; a name starting with `boink_` is `NAME CLASH` |
| Places | The handler's place (messages, `boink explain`, the source map) is the start of its body, after the bars |
| Type | `Str`; a subscription's own type when its schema entry has a `value` (`<boink:frame on={\|t\| bar = bar.step(t)} />`: `t` is an `F64`, 4.7) |
| Not used | A name the body does not read gives no binding in the generated code (no Roc warning). Prefer `_` |
| The `Ctx` parameter | The second parameter, after a comma (4.5.1) |

#### 4.5.1 The `Ctx` parameter

A handler that needs its `Ctx` (effects, tasks, replies, focus, edits it reports) names it as a second lambda parameter; the author picks the name. A handler that does not need it keeps one parameter. There is no implicit `ctx` (boink 0.0.3, user decision 2026-12-11).

```
onclick={|_| count = count + 1}                          # pure: no Ctx
onclick={|_, ctx| ctx.after!(2000, |m| { ..m, flash: "" }); flash = "Saved"}
oninput={|text, c| c.log!(text); draft = text}           # any name
<boink:effect name="poll" run={poll!} />
```

| Rule | Detail |
|---|---|
| Form | `\|e, ctx\|`: the event's parameter (a name or `_`) first, the `Ctx` second, comma-separated as in a Roc lambda. Every handler attribute (`on<event>=`, `on=` of a subscription; `do=` of `<boink:effect>` has its own `Cmd`, docs/EFFECT_DESIGN.md 6); not `bind:` |
| Binding | The name reads `boink_ctx`, the `Ctx(Model)` of the act; in an `{#each}` item, `Ctx.zoom(boink_ctx, boink_zoom_K, d)`, the item's `Ctx` of the innermost `{#each}` (4.3). The same in a `{#match}` case, an `{#await}` part and a snippet body: the handler's own parameter, never a name of the block |
| Table | A handler with a `Ctx` parameter is in the act table `boink_acts_with!` (the row "Two act tables" below), as is a handler with an effect statement (a `name!` call) or an edit report; any other is pure. `\|e, _\|` is the same as `\|e\|` |
| Not used | A `Ctx` parameter the body does not read still makes the act a `Ctx` act. Prefer one parameter |
| Name | Checked as the event's parameter (4.4): a model field, a prop, `model`, a template name in scope, a Roc keyword or a `boink_` name is `NAME CLASH` or `HANDLER PARAMETER`. The two parameters have different names. `ctx` is not reserved: a field, a prop or a `<script>` name may be `ctx` |
| `ctx` with no parameter | A handler that reads `ctx` with no `Ctx` parameter (the form before 0.0.3) is boink error `HANDLER PARAMETER`, which gives the rewrite: `` `ctx` is not bound: name the handler's `Ctx` as its second parameter, `onclick={\|_, ctx\| ...}`. `` |
| Components | The handlers of a component are pure (version 3): a `Ctx` parameter there is boink error `COMPONENT`. `<boink:effect>` works in a component (docs/EFFECT_DESIGN.md 7). A page or layout of `routes/` (4.6, RT2) is the exception: its handlers take the root's `Ctx` |
| Items of a part value or a payload | A handler with a `Ctx` parameter in an item of an `{#each}` over an `{#await}` part value or a `{:case}` payload is `AWAIT EACH` or `MATCH EACH`, at the parameter |
| Language server | Hover on the parameter gives `Ctx(Model)` (in an item `Ctx(Item)`); completion offers it in the body and offers no `ctx` in a handler without it; the `HANDLER PARAMETER` error above is a diagnostic at the name |

Custom element events (CE1). On the html target (schema field `custom_events`, docs/BOINK_SCHEMA.md 11.2), a handler can listen to an event that is not in the schema's `events` list, such as the events of a custom element library:

| Rule | Detail |
|---|---|
| Where | The tag has a hyphen (`<sl-input onsl-change={...}>`, `<my-list onpicked={...}>`), or the event name has a hyphen (`<div onsl-change={...}>`, a wrapper that gets the bubbling event of each custom element in it). No DOM event has a hyphen, so such a name is never a typo of one. `<div onmychange={...}>` stays the error UNKNOWN EVENT, with its "Did you mean" |
| Name | Lower-case letters, digits and `-` after `on`. Another character (`onmy_change`, `onmy:change`) is UNKNOWN EVENT |
| Upper case | A name with upper-case letters (`onmyChange`) is EVENT CASE: HTML reads attribute names in any case. To listen to a case-sensitive event name (`myChange`), use `Html.on("myChange", ...)` in a plain view, placed with `{@render V.view at f}` |
| Value | A handler in braces, with its parameter, as every `on<event>`. A text value or no value is ON ATTRIBUTE (section 7) |
| `e` | The target's `value` property as a `Str`, else "". A form-like custom element keeps its value there (`onsl-change={\|v\| name = v}`). `onx\|name={...}` reads another property, or a value in the event's `detail` (CE2 below) |
| Delivery | As every handler: the runtime listens on the root in the capture phase. The handlers of a custom element run after the element's own listeners, because these can change its `value`. If a listener stops the event before the event comes to the element, the handlers do not run. A bubbling event reaches the element's handler, then the handlers around it; a non-bubbling event reaches only the element's own handler; `\|stop` and `\|prevent` work. An event from a shadow root reaches its host's handler when the event is `composed` |
| Other targets | DVUI and macOS have a closed list of events: an event that is not in `events` is UNKNOWN EVENT |

Values of custom elements (CE2). On a tag with a hyphen, the html target (schema field `custom_elements`, docs/BOINK_SCHEMA.md 11.2) gives values to the element and reads them back. The page loads the script of the element, for example in `www/index.html`:

```
<vaadin-grid items={rows} bind:selected-items={picked} onactive-item-changed|detail.value={|row| last = row.name}></vaadin-grid>
<sl-switch bind:checked={dark}>Dark</sl-switch>
```

| Form | Detail |
|---|---|
| `name={expr}` | Text, `Bool`, numbers, lists, records and tags. The runtime sets the property `name` if the class of the element has it. It compares names without `-` and case (`help-text` is `helpText`). Without such a property, text and numbers are an attribute, `True` is an attribute without a value and `False` is no attribute. A list or a record is then an error in the console |
| Before the definition | An element whose script comes later has the attributes only. When the browser defines the element, the runtime gives it all values. Attributes that it had before stay |
| Attributes of every element | `class`, `id`, `slot`, `title`, `hidden`, `data-*`, `aria-*` and the others of the HTML standard are attributes, as on any element. The runtime sets no property that `HTMLElement` has (`innerHTML`) and no function. A URL name (`href`) takes no `javascript:` text |
| A type of the app | A nominal type with `to_str` is that text. Boink knows the type of a path (`user.color`), but not of a call: write `pick(user).to_str()`. All other types need a JSON form |
| `bind:name={path}` | Binds any property. The runtime reads the property at `input`, `change`, `show`, `after-show`, `hide`, `after-hide`, `open`, `close` and `toggle`, at the same names with the prefix of the tag (`sl-input`), and at `<name>-changed`. It reads only at events of the element itself |
| `on<event>\|name={\|v\| ...}` | `v` is the property `name` of the element that has the handler. The type of `v` comes from its use. If the body only calls a method of `v`, Roc cannot find the type: call the function by its full name (`Str.trim(v)`) |
| `on<event>\|detail.path={\|v\| ...}` | `v` is the value at `path` in the event's `detail`. A missing value is `null` |
| A value of another type | The handler or the bind does not run. The console has the line of the template, the element, the event and the reason |
| After a handler | After a handler or a bind of the element, the runtime sets `value`, `checked` and the bound properties that differ from the model. Without a handler, the element keeps what the user did |
| Equal values | The runtime does not set a property that has an equal value (compared as JSON) |
| Changes by the element | The render law and hydration skip the attributes of a custom element, and the children that the view did not make |
| HTML of a page | The server and the static export write text, numbers and `True` as attributes. They leave out lists and records |
| Other targets | A list or a record on such a tag is CUSTOM ELEMENT on Blitz. `bind:name` is BIND and `\|name` is MODIFIER |

JavaScript components (docs/design/js-components-design.md). `import Chart` with a file `Chart.js` beside the template is a component of that file, and boink leaves the import out of the generated module. [GUIDE](GUIDE.md#javascript-components) has the rules for the author. `zig/boink/src/jsfile.zig` writes each use as an element after the load pass, and the generator reads that text:

| Use | Element |
|---|---|
| `<Switch bind:checked={dark}>` with `export default 'sl-switch'` | `<sl-switch bind:checked={dark} data-js="boink:js/Switch.js">` |
| `<Chart points={points} bind:picked={picked}>` with a function | `<boink-js data-js="boink:js/Chart.js" props={{ points: points, picked: picked }} onjs={...}>` |

| Part | Rule |
|---|---|
| The default export | A tokenizer reads the file. `export default` with a text, up to a `;` or the end of the line, is a web component. All else is a function, and the browser reports what is none |
| `data-js` | The mark is in the wasm. site.zig puts only the files into the site whose mark is there, and `js.js` finds the elements by it |
| `js.js` | It defines `<boink-js>` and loads the files. The boot starts it after the mount, so hydration reads the page before a component changes it. A site without such a component does not have it |
| `onjs` | The event of `send`. Its data has a line `name JSON` for each value. The act decodes each one and writes the binds in one step (`Js.sent`) |
| The content between the tags | The children of `<boink-js>`. A shadow root shows them, or `node`, which stands beside them |
| `boink dev` | The boot names each file with a hash of its text, so an edit is a new boot also where only the pages of an export are new |
| The bundle | When a component file in use has an import or is `.ts`, site.zig gives all files in use to `bundle.zig`, which runs the esbuild of the app: the native program, by its real path inside the app directory, with no shell, fixed arguments and an empty environment. The boot loads the stylesheet of a file before the file. `.boink/<app>/js-files` has the files of the bundle, which `boink dev` watches together with `node_modules/` |

#### Files of npm packages

An attribute `src`, `href`, `poster` or `srcset` can name a file of an npm package by its path (`src="node_modules/@acme/icons/sun.svg"`, [GUIDE](GUIDE.md#files-of-npm-packages)). `pkgfile.zig` has the rules.

| Part | Rule |
|---|---|
| The path | Relative, with a part `node_modules`. It is from the directory of the template, or of the file that a plugin made the template from. No such path can be a page or a file of the site |
| The pass | It runs after the load pass and before that of the `.js` components. It writes the new value after the source, as those do, so a message points at the user's text. A template without `node_modules` does not change |
| A hole | Each string literal that is a path is replaced, and the other tokens stay |
| The file | `plugin_path.zig` (`packageFile`) follows the link of the package, which the package manager made. The real file must be in the real directory of the package and have no hidden name |
| The site | `<stage>/npm-files` has the files that the templates of a build name. `boink site` puts them into `_boink/` and stops when one of them has changed since the build of the wasm |
| `www/` | site.zig changes the text of `www/index.html` and of the stylesheets on the way into the site. The files in `www/` stay |
| `boink dev` | `<out>/site/packages/` has the named files and the changed stylesheets. The server gives these and no other file of a package. An edit that names a new file is a build |
| `npm` of `Build.roc` | `npm.zig` writes `.boink/package.json`, copies the lock file beside `Build.roc` to `.boink/`, starts the package manager there, and copies a new lock file back ([GUIDE](GUIDE.md#npm-packages-from-buildroc), docs/design/npm-packages-design.md) |
| The request | The reply of the plugin runner to `configure` lists in `ops` the requests that its platform knows. boink sends `npm` only when it is in the list, so an older platform works and installs nothing |
| No new install | `.boink/node_modules/.boink-record` has the tool, the system, the manifest and the lock file of the last install. The same text starts no program |
| Trust | Fixed arguments and no shell. Names and versions are checked and stand only in the manifest. Install scripts are off by option and by environment. After an install boink looks for each package in `.boink/node_modules/` |

Edit statements (boink 0.12.0, `docs/BOINK_WRITES.md` 3.4, W5): a write `xs = xs.op(args)` of a model field `xs`, whose arguments do not read `xs`, or `xs = []`, is an edit of the list:

| Statement | Edit report | Note |
|---|---|---|
| `xs = xs.append(e)`, `xs = xs.prepend(e)` | `append 1`, `prepend 1` | |
| `xs = xs.concat(ys)` | `append` with the length of `ys` | `ys` is evaluated once |
| `xs = xs.drop_at(i)` | `remove i` | only when `i` is in range |
| `xs = xs.swap(i, j)` | `swap i j` | `List.swap` gives a `Try`: as a statement boink checks the bounds, and out of range the list stays as it was (no report) |
| `xs = xs.insert(i, e)` | `insert i 1` | `i` up to the length, else as `swap` |
| `xs = xs.update(i, f)`, `xs = xs.set(i, e)` | `update i` | as `swap` |
| `xs = []` | `clear` | |
| `xs = xs.map(f)`, `xs = xs.map_with_index(f)` | `patch <mask> <indexes>`, or `patch <mask>` when more than half of the items changed | `Ctx.edit_map!`: every item is written; the report names the items whose compared fields changed, and one mask of those fields. Only when boink can compare the item type (below), else a plain write |
| `xs = xs.keep_if(p)`, `xs = xs.drop_if(p)` | `remove <indexes>`, or `keep <indexes>` when fewer items stay than go | `Ctx.edit_keep_if!`: no report when every item stays |

A reporting map (boink 0.0.5, PF E3) compares the old and the new item in generated `boink_same_<xs>` (no Roc body is parsed): one entry for each item path that a node in the items of a stored `{#each}` over `xs` reads (holes, attributes, keys, `{#await}` keys, component props, inner each sources), at the depth of the read (`r.pos.x`), cut at a list (an inner list compares whole) and at an optional field (`.?f`); the key fields come first; a read of the whole item is one entry. A float compares by its bits (`to_bits`: `0.0` and `-0.0` differ), any other value with `==`. Bit k of the mask is entry k, and the same entries, in the same order, follow `=` on the stored mark of each stored each over `xs` (`= rows.id rows[].label`): a key field or the whole item as its plain path (the host then reconciles in full), any other field as an item label (the host refreshes the named items, and in them only the holes that read a field of the mask, with no keys call; `docs/BOINK_WRITES.md` 3.4). The statement is a plain write, at today's cost, when the item type is not comparable (a nominal or opaque type, a type variable, a function, an open record or tag union, a type of another module, floats in a list, a tag or an optional field), when its function reads `xs`, or when the handler does not report on `xs` (the rule below); past 58 entries the table is the whole item. `boink explain` shows each such statement with what it reports or why it is a plain write, and a note at a full write of a stored list (`xs = f(xs)`, `model = ...`). The list is taken out of the model while the walk runs (`boink_l1 = $boink_m.xs`, then `xs: []`), so the walk writes it in place.

A handler at the root (not in an item or a component, not `\|quiet`, not a subscription) whose every write of `xs`, also under `if`, is an edit, reports each edit while it runs (`Ctx.edit!`, so it becomes a `Ctx` handler) and names the list with `=` among its labels: `click =rows next_id`. The labels follow the event in the op's `a`, and the host takes the write set from them (5.11). Only a field that an `{#each}` at depth 0 shows as stored (5.11) is named. A report runs where its statement runs, so an `if` branch that does not run reports nothing; a guarded edit (out of range) reports nothing. Not edits, so no report and no `=`: any other write of the list in the handler (`xs = f(xs)`, `model = ...`). An edit in a loop (`for x in xs { ys = ys.append(f(x)) }`, boink 0.16.0) reports one edit for each iteration; the host keeps the reports in a growable list, with no limit for each act. Since boink 0.17.0 (V2) an act with an edit report also sends the base report (`arm 1`) first: the host trusts "no edit report" only after it (`docs/BOINK_RUN_WRITES.md` 3.4).

Arm sets (boink 0.17.0, step V2, `docs/BOINK_RUN_WRITES.md` 3 and 15): each arm of a handler (a run of leaves in a nested statement group: an `if` or `else` block, a `match` branch, a loop body) has its own write set, and the act tells the host which arms ran. The host then wakes the readers of those arms and of the rest of the body only. A key that changes nothing wakes nothing: the template TodoMVC (V3) and the calculator `examples/calc` (V3c, a `match` on the key) count the hole calls of each key in their e2e tests (`docs/BOINK_RUN_WRITES.md` 16, 17).

| Rule | Detail |
|---|---|
| Which acts | A handler at the root or in an item with at least one arm, not in a component, not a subscription, not on the view lowering (DVUI), whose write set is not all (an arm with `model = ...` turns it off), at most 58 arms. An act with an edit report and no arm sends the base report only |
| The mask | `var $boink_a = 1.U64` first (bit 0: the act ran), `$boink_a = $boink_a.bitwise_or(<2^(k+1)>)` as the first line of arm k. An arm in a loop sets its bit once for the act |
| Two act tables, a pure act | The module keeps two act tables: the pure table `boink_acts` and the table `boink_acts_with!` with a `Ctx` for the acts that use one: a handler with a `Ctx` parameter, an effect statement, or an edit report. The parameter decides, not a name in the body. Not one `Ctx` table for every act: `TestHost.fire_on` runs pure handlers only, and a handler with a `Ctx` stops it with a crash (`docs/BOINK_RUN_WRITES.md` 15.2). A pure act returns `($boink_m, $boink_a)`; every pure act of the module then returns a pair (`($boink_m, 0)`: no arm). The op's act (`boink_ab`) sends `Ctx.edit!(ctx, "arm", mask)` when the mask is not 0. The view's handler drops the mask (`.0`), so `TestHost` runs the act as before. The view calls `boink_acts_with!` through the box `boink_acts_box`, so Roc solves the lambda sets of the table once and not for each handler; the op list calls it directly |
| An act with a `Ctx` | Sends `Ctx.edit!(boink_ctx, "arm", $boink_a.to_str())` at its end |
| The op | `b` is the static set, then `#b<base>` and one `#<mask>` for each arm: `"3 #b0 #1 #2"` |
| `boink explain` | `arm k  writes ...` at the first leaf of each arm, `rest  writes ...` (the base) at the handler (R1's `run` rows are gone); the hover of a handler lists them, the hover of a leaf shows its arm |

Two field writes to one item, one after the other (`todo.editing = Bool.False; todo.draft = todo.title`), are one item update (option 2f, `docs/BOINK_RUN_WRITES.md` 12.7): `boink_over_K($boink_m, boink_env, boink_d, |todo| { ..todo, editing: Bool.False, draft: todo.title })`. The write set stays the two fields. Only when nothing but white space is between them, the fields differ, and a later write reads the item only at a field no earlier write of the group wrote and reads no other template name. The Escape arm of the TodoMVC template's edit field is one (V3).

### 4.6 Components, snippets, plain views (version 2)

A component is a `.boink` file with `<script lang="roc" component>`. It declares its bindable props in a record alias `Binds` and its value props in `Props`. It works on parts of a root model it does not know: the use site gives one `Scope` record for each bind (`bind:name={path}`), in the props record, and every function of the component takes the env step and the props record.

```roc
# Use site (Shop.boink): <Counter bind:count={item.tally.count} bind:step={item.tally.step} label={item.name} />
boink_bind_1_count = { get: |boink_m, boink_env, boink_d| boink_item_0(boink_m, boink_env, boink_d).tally.count, over: |boink_m, boink_env, boink_d, boink_f| boink_over_0(boink_m, boink_env, boink_d, |item| { ..item, tally: { ..item.tally, count: boink_f(item.tally.count) } }), modes: 1.U8 }
boink_prop_1_label = |boink_m, boink_env, boink_d| { item = boink_item_0(boink_m, boink_env, boink_d); item.name }
... Keyed("\u(2)count:/items[].tally.count step:/items[].tally.step", Counter.view(1, { count: boink_bind_1_count, step: boink_bind_1_step, label: boink_prop_1_label })) ...

# Component (Counter.roc): reads and writes through the binds, holes take step and props.
$boink_m = (boink_props.count.over)($boink_m, boink_env, boink_d, |count| count + boink_r1)
boink_on = |boink_step, boink_props, boink_event, boink_mode, boink_i| On(boink_event, boink_mode, Pure(...))
boink_view = |boink_step, boink_props| View.el(...)
```

| Part | Meaning |
|---|---|
| `step` | the first parameter: env entries above the component (the depth of the use site, plus the parent's `step`): an `{#each}` in the component reads `env.get(d + boink_step + depth)` |
| `get`, `over` of a bind | read and modify the part, from the root model and the env (the part may be an item, or a field of an item) |
| `modes` of a bind | a mask on the write modes the component infers for itself (5.6): `7` at the root; `5` (no quiet bit) when the part holds a list an `{#each}` shows or a key reads (since boink 0.14.0 the only quiet bit is a `select`'s, mode 3); `1` in an item, where a handler of the parent would have mode 0 or 1. A handler's mode is masked by the `modes` of the binds it writes only (`U8.bitwise_and(5, boink_props.count.modes)`) |
| the write base | one named path for each bind (`\u(2)count:/... step:/...`): the engine joins a relative label to the path of the bind of its first segment (docs/BOINK_WRITES.md 3.1) |

A bind is one path. A component that works on a record as a whole has one bind of the record type (`Binds : { c : Counted }`, `<Card bind:c={a} />`); a component that reads separate fields has one bind for each field. A parent that stores the part writes the type `Child.Binds` (`total : Counter.Binds`) and binds each field. A component with no binds has no `Binds`. The records are structural, so the component's functions say only what `Binds` and `Props` declare (`Gen.scopeSig`): the model type and the rest of the record stay open. A component has no `Ctx` handlers (a page or a layout has, below). Props are functions of `(boink_m, boink_env, boink_d)`, so a prop can read an item.

The type of a value prop holds at both sides. The component's module exports each one under the name `Prop_<name>`, in the scope where `Props` is written, so a type of the component's script or imports needs no import at the use:

| Place | What boink writes |
|---|---|
| The component | `Prop_level : U64` in the module block; its functions have the parameter type `{ level : _, List(U64), U64 -> U64, .. }` |
| The use, in an app | `boink_prop_0_level : Model, List(U64), U64 -> Lvl.Prop_level` |
| The use, in a component | `boink_prop_0_level : ... -> (_, List(U64), U64 -> Lvl.Prop_level)` |
| A slot argument | no declared type: roc infers it from the `{@render}` |
| `route` and `nav` of a route file | `_` when the file does not name `Route` or `Router` |

An alias costs no code. An optional field (`level ?: U64`) is the error PROPS, and a type `Prop_<name>` in the component's script for a prop of that name is NAME CLASH.

Errors of a use: a `bind:` that is not a field of `Binds`, a value prop given as a bind, a field of `Binds` with no `bind:` (COMPONENT PROP, errors, from the scope check); a `bind:` value that is not a path or not a place, such as a derived value (BIND). A type mismatch of a bind is roc's, at the props record of the use: `boink check` maps it to the tag of the use (golden err_bind_type); roc's text names the field.

#### Pages and layouts (RT2)

A route file, `routes/.../Page.boink` or `Layout.boink`, is a component that the router uses (gen `Options.route`; the route scan gives its role, the type of its parameters and the layouts above it). Its `<script lang="roc">` is not marked `component`, and its state is `Model`:

| Name in the file | What | Writable |
|---|---|---|
| the fields of `Model` | bindable props: the router binds each one (`bind:likes={m.likes}`), so a write is labelled with its own path | yes |
| one name per layout above it (`root`, `posts`) | a bindable prop of that layout's `Model` type (`bind:root={layouts.root}`); boink imports the layout's module | yes |
| `params` | a value prop: the record of the parameters of its segments (only when they have some) | no |
| `route`, `nav` | value props: the current `Route` and the `Router.Nav`; boink imports `Route` and `core.Router` when the file names them | no |

Its handlers may take a `Ctx`, the root's (also in an `{#each}` item: there is no item `Ctx` in a route file), so `Router.push!(ctx, ...)`, `ctx.log!` and tasks work as at the top of an app template. `ctx.at(...)` names its `Model` fields and the layouts' names (`ctx.at(likes, user: root.user)`): each writer reaches its place through the bind's `get` and `over` with the env of the handler's call, and its token is relative (`>likes`), so the engine joins it to the use's write base as a handler label. A handler with a `Ctx` that writes a bind has its mode masked by the bind's `modes`, from the table `boink_modes_with`. The script defines `init` (its state from `params`, or for the root layout from the flags: `Str -> Model`), required with a `Model` and refused without one, and the optional `guard`; both are known names, so members of the module (`RoutesPostsIdPage.init`) for the router, in `<script>` or `<script public>`. A layout renders the pages below it with `{@render children()}`, its one slot; a page has no slot. Errors: NAME CLASH (a `Model` field named `params`, `route`, `nav` or a layout's name; two layouts with one name), `PAGE` or `LAYOUT` (`component`, `model=`, `Binds` or `Props` in its script; `init` missing; a slot), PLACE (`ctx.at` of something else). The route scan (below) gives these names; `boink emit` and `explain` of a file outside a tree take them as flags, `--route=page|layout`, `--route-params=<type>` and `--route-layouts=<name>:<Module>,...`, and a template that uses route files takes `--route-sibling=<Module>;page|layout[;<type>[;<layouts>]]` for each (golden `tests/boink/routes_page`, a router written by hand).

#### The route tree (RT3)

An app with a `routes/` directory next to `app.roc` gets its router from the files there (zig/boink/src/routes.zig). A directory is a URL segment; `Page.boink` is a URL, `Layout.boink` wraps the pages at and below its directory:

| Directory | Segment | Parameter |
|---|---|---|
| `about/` | static: letters, digits and `-._~` | none |
| `[slug]/` | any one segment | `slug : Str` |
| `[id=U64]/` | a segment that `U64.from_str` reads (`U8` to `U64`, `I8` to `I64`, or a type module of the app, `Slug.roc` with `from_str` and `to_str`); one it refuses goes on to the next page | `id : U64` |
| `[[lang]]/`, `[[n=U64]]/` | one segment or none | `lang : Try(Str, [Missing])` |
| `[...rest]/` | the rest of the path, zero or more segments; the last directory of its branch | `rest : List(Str)` |
| `(auth)/` | none: a layout level only | none |

| Name | Rule |
|---|---|
| Module | `Routes`, the segments' words in UpperCamel (groups too), then `Page` or `Layout`: `routes/posts/[id=U64]/Page.boink` is `RoutesPostsIdPage` |
| Route tag | the static segments and parameter names in UpperCamel, joined (`PostsId`, `LangDocs`); `/` is `Index`; a group adds nothing |
| Layout state | its directory in snake case (`posts`, `auth` for `(auth)`), `root` for the root layout; a layout with no `Model` has none |
| Priority | segment by segment: static, typed, `Str`, optional (typed first), rest; a shorter path before a rest |

The scan writes two modules into the app's copy, which `boink emit Route` and `boink emit Routes` print (`--app=app.roc` for its `Build.roc`, `--out=<dir>` to write them and `Routes.boink`):

- `Route.roc`: `Route := [Index, About, PostsId({ id : U64 }), ...]` with `is_eq : _`, `href : Route -> Str` (each parameter percent-encoded; no trailing `/`) and `parse : Str -> Route` (one trailing `/` and the query and fragment ignored), and an expect `Route.parse(Route.href(r)) == r` for a value of each tag. The prefix of every URL is `Build.roc`'s `Web.base` (`/docs`) for Path URLs or `#` for `Web.urls(Hash)` (RT16): `href` writes it, `parse` takes a URL with it or without it. A tree whose pages do not take every URL has the tag `NotFound(Str)` and the warning ROUTE FALLBACK, which names the fix (`routes/[...path]/Page.boink`).
- `Routes`, the router template, as `.boink` text (rt-router.md section 7): its `Model` is `{ nav : Router.Nav, route : Route, page : Page, layouts : Layouts }`; `Page` is a union that mirrors the layout tree (`PostsTree(PostsTree)`; a tree tag carries its layout's parameters when it has some), each page tag holding its parameters and its `Model`; `Layouts` holds each layout's state for the app's lifetime. Its root is the schema's neutral group (BOINK_SCHEMA.md 26) around `<boink:port name="boink.nav">` (a navigation: `Router.event`, `Router.apply`, `Route.parse`, and a page's `init` only for a new route value), `<boink:effect key={verdict_key(model)}>` (the guards, root layout down, then the page's: a `Redirect(r)` replaces the URL), and the root layout around `{#if is_shown(model)}{#match page}...{/match}{/if}`, so a guarded page never mounts and every payload stays writable. Each use binds the page's `Model` fields one by one and each layout above it by its name. `<script public>` has `start : Str -> Model` (the flags: line 1 the URL, line 2 the history index, the rest for the root layout's `init`) and `verdict : Model -> [Show, Redirect(Route)]`. `<script>` has `init!`, a name that boink knows, which sends `Router.start!` with the base and URL form. An app is `Model : Routes.Model` and `main = App.{ init!: Routes.init!, view: Routes.view, ops: Routes.ops }` (an `init!` that calls `Routes.init!`).

Errors, at the file (or the first file below the directory) they name: ROUTE FILE (a file other than `Page.boink` or `Layout.boink`), ROUTE CLASH (two pages, or two choices of a page's optional segments, that match the same URLs; a page that the pages before it leave no URL), ROUTE NAME (a directory that is no segment, `_boink`, a tag or module made twice, a layout state named by a Roc keyword or `root`), ROUTE PARAM (a parameter that is not a field name, a type that is no integer and no type module of the app, a typed rest, one name twice in a path, a segment below a rest). `Route.roc`, `Route.boink`, `Routes.roc` or `Routes.boink` of the app's own is an error: the tree makes those modules. `boink emit` and `explain` of a file under `routes/` give it its names from the scan; the `--route...` flags above still name a file by hand. The language server reads the tree too: a route file has its names (completion, hover) and the scan's messages at the file they name. `boink dev` builds again when a file of the tree changes (level 1: the pages and layouts are components). Goldens: `tests/boink/routes_basic` (the tree of rt-router.md section 3), `routes_optional`, `routes_base` and `routes_hash` (a `Build.roc`), `err_route_clash`, `err_route_name`, `err_route_param`, `err_route_file`, `err_route_names`, `warn_route_fallback`.

#### Children (JF7)

A use of a component can give it content, and the component renders the content in its slots. Examples: `examples/slots`, `examples/slots_nested`, `examples/slots_args`; spec: `tests/spec/specs/slots.scm` on the web, Blitz, DVUI and macOS runners.

| Topic | Rule |
|---|---|
| A slot | In a component, `{@render name(args)}` where `name` is not a snippet of the template: a required slot, a single tag; the use must give it content. Or `{#render name(args)}{:else}fallback{/render}`: an optional slot, a block whose `{:else}` part (as in `{#each}`) is shown when the slot's list is empty, that is, when the use gives no content for it. Before `{:else}` the block is empty; `{#render name()}{:else}{/render}` is an optional slot that shows nothing. The body is not the content of the slot: it is the fallback shown when the use gives none. A template snippet and a plain Roc view take `{@render}` only |
| Content | At a use, the markup between the tags that is not a `{#snippet}` is the slot `children`. A `{#snippet name(params)}` between the tags is the slot `name`. `children` with arguments is written `{#snippet children(x)}` |
| Names in content | The scope of the template that writes the content: its fields, the items and constants around the use, and the parameters of the snippet. The fields and props of the component are not in scope (lexical, as a snippet). Handlers, masks and labels in content mean what they mean next to the use, also when the template that writes the content is a component |
| Arguments | Each render of a slot gives the same number of arguments, and the snippet takes that number of parameters. An argument is read-only: a write, `bind:` and `select=` through it are errors. Content can run an `{#each}` over a list in an argument |
| The place of a slot | A child of an element (any number of roots), or the whole body of a block: a branch, a `{:case}`, an item, a `{:then}` part. There the content is one element or block, checked at the use. A slot that the component forwards as a root of the content of such a slot of another component takes one root too |
| Rendered zero, one or many times | Each render is its own blocks. A slot in the component's `{#each}`, or with arguments, or forwarded, is a function of the arguments and the depth of the each around it |
| In the component's `{#each}` | The each around a slot render refreshes all its items on each write that reaches it |
| Forwarding | `{@render children()}` in the content of another use gives this component's slot to that component. It is ordinary content of that use |
| Component uses in content | Allowed, with content of their own. A component can use itself as a recursive part (4.6b); a self-use in slot content is REC PLACE. Components that use each other are COMPONENT CYCLE |
| Read sets | A hole in content reads what it reads next to the use. A hole that reads a slot argument reads the state path of the use and the paths that the props of the use read. The index of an `{#each}` over a list in a slot argument (`{#each item.tags as t, i (t)}`) has its own path (`item@0.tags#`: the argument, the number of its content, the path of the list). No write overlaps it: a hole that reads only the index is called when its item moves, and not for a write that keeps the item in its place. `boink explain` shows the path. A node of the component that holds a slot render reads the use |

Which form a `{@render}` takes is decided before the types are known, in this order (R1 to R4; the value form is R4):

| Id | Form | Meaning |
|---|---|---|
| R1 | `{@render name(args)}`, `name` a snippet of the template | The snippet, expanded in place. A snippet, a slot or a value with the same name is NAME CLASH |
| R2 | `{@render name(args)}` in a component, `name` a slot of the component | The slot. A `<script>` function or an imported value with that name is NAME CLASH |
| R3 | `{@render Mod.view}`, `{@render Mod.view at p}` (a qualified name, no arguments); or any expression at the root of an app template with no `key=` that reads no template name | A stateful layer 3 view on a lens. A `View({})` value here is a Roc type error at the `{@render}`, with the hint RENDER TYPE: write `{@render View.stateless(e)}`, or read a template name |
| R4 | Any other expression: a call with arguments, a `<script>` function, a name bound to a value (a prop, an item, a `{@const}`, a match payload), `key=`, or any expression in a component or an item | The value form (4.6a) |

`at p` in a component, an item or the content of a use is RENDER, with the hint to write `{@render Mod.view(x)}` for a view built from values.

| Error (`SLOT`) | Where |
|---|---|
| The component has no slot of that name (a `{#snippet}`, or content with no `{@render children()}` in the component). The message lists the slots of the component | at the use |
| The use gives no content for a required slot (a slot with no `{#render}` fallback anywhere in the component, also one that the component forwards from another). The message names the component and the slot, and says to give the `{#snippet}` or the content, or that the component can make the slot optional with `{#render name()}{:else}...{/render}` | at the tag of the use |
| `{#render}` with content before `{:else}`, or with no `{:else}` (`{#render name()}fallback{/render}`) | at the `{#render}` |
| A slot is given two times (two snippets of one name, or content and `{#snippet children()}`) | at the use |
| The snippet's number of parameters is not the slot's number of arguments; content between the tags for a `children` slot that takes arguments | at the use |
| More than one root for a slot that is the whole body of a block, or that the component forwards into such a slot | at the second root |
| A write of a slot argument or of a part of one; `select=` on an `{#each}` over a slot argument | in content |
| Two renders of one slot with different numbers of arguments; a slot in a part of an `{#await}` | in the component |

A slot render without the parentheses (`{@render name}`) reads `name` as a value. A slot is not a value, so the error is `NOT IN SCOPE`, not `SLOT`.

| Target | How a slot is built | Test |
|---|---|---|
| html (web, Blitz) | The template ops: the slot record holds the op list of each content, and the component splices it where the slot stands (local op codes 102, 103 and 104, resolved before the host sees the list). Each content root starts with marks that restore the label scope and the write base of the template that writes it | goldens `tests/boink/slots*`, `tests/e2e/slots_test.roc`, `slots_nested_test.roc`, `slots_args_test.roc` |
| DVUI | The view: a slot is a list of views, or a function of the arguments and the each depth that gives one. Each content root is in `Keyed` marks: the label scope `/` and no write base in an app, the slot mark of the module in a component | golden `tests/boink/target_dvui_slots`, script `slots.txt` (`zig build dvui-tpl`) |
| macOS | The template ops, as html, and the view for the test host | golden `tests/boink/target_macos_slots` |

Tools: `boink explain` checks the scope of each hole in content against the rules of the language server. The language server gives, on hover of a slot argument, the argument in the component and its type when the argument is a path; on hover of a slot's name in its render, how a use gives the slot; and the definition of the name of a `{#snippet}` at a use is the render in the component.

A snippet is expanded where it is rendered, in both passes, so each use has its own holes and its own analysis: an argument that is a path (`{@render field("Flash", flash)}`) is an alias, and `value = e` in a handler `{|e| value = e}` of the snippet writes `flash`; any other argument is a constant. A snippet renders itself as a stateless recursive snippet (RS1 to RS5), or as a recursive part with state (4.6b, REC1 to REC12). A snippet body sees only its parameters and the model (lexical scope), not the names at the render site. A name of the snippet and the same name at the render site are two names, also in one hole (SN1): `{@render inner(sq.a.concat("!"), card.sub)}` in a snippet with the parameter `sq` gives `inner(sp, sq)` the `sq` of the caller in `sp`. The generated code binds the names of a constant in a block of its own when one of them is another name (or none) where the constant is read. A parameter may have any name that does not start with `boink_`, and two parameters of a snippet have two names. In a handler `ctx` is the handler's `Ctx`, also in a snippet with a parameter `ctx` (which the handler cannot read or write).

`{@render Mod.view at p}` embeds a layer 3 view on the root field path `p` with `Lift.focus`; without `at`, the view is on the whole model. The view is built one time, so it cannot read template names.

#### A view built from data (`{@render e}`, PV1 to PV12)

A template shows a plain Roc view that the app builds from template values. The form is R4 (table in 4.6). The guide has an example (GUIDE, "A view built from data"). Every target takes it.

| Id | Rule |
|---|---|
| PV1 | Place: where an element can stand. An app template, a component (a routed page or a layout too), a block part (`{#if}`, an `{#each}` item, a `{#match}` case, `{#key}`, an `{#await}` part), a snippet body, slot content. It is one node of its parent. In the content of `template`, `noscript`, `iframe`, `xmp`, `noembed` or `noframes` it is INERT HOLE |
| PV2 | Type: `e` has the type `View({})`, the core view with the empty state. A view built with `Html.el`, `Html.text` and static attributes has it with no annotation. Boink converts it to the template's state type with `View.stateless` (handlers, subscriptions and tasks are left out, PV5) |
| PV3 | Names: `e` and `key=` read template names as a text hole reads them: fields, props, items and their index, `{@const}` names, snippet parameters, match payloads, slot arguments. The read set is the read set of a text hole with the same expression |
| PV4 | Refresh: the node keeps the values of the names it reads (with `key=`, the text of `k`). A write to a read name runs the view again. A value equal (`==`) to the kept one: nothing happens and `e` is not evaluated. Not equal: `e` is built, and the new view takes the place of the old one as `View.computed` does. Without `key=`, a read name whose type has no `is_eq` is the error VIEW KEY |
| PV5 | Stateless: a handler in `e` is left out. The check build prints a `refused` line that names it, for example `onclick left out: {@render} has no state`. A subscription or a task becomes empty text, an `{#await}` shows its pending part. Holes and blocks (`{#each}`, `{#if}`, `{#match}`) stay and read the state `{}` with their own env. Writes from a view in a template are 0.0.8 work |
| PV6 | Server render: `Html.render` prints the view at its place, with the escaping and the refusals of every other view. It needs no DOM |
| PV7 | Hydration: the browser builds `e` from the same model (the flags) and adopts the server nodes. No full mount and no repair line, for a view that follows the HTML content model. A view that breaks the content model (a `div` in a `p`, an `a` in an `a`) gets a full mount of that part, and the check build prints the repair line with the place of the `{@render}`: ` in {@render} at Page.boink:14:21` (file, line and column). A value in an `{#await}` part has no place in the line |
| PV8 | Security: no new raw path. The view goes through the printers and the runtime of every other view, with all XS1 rules. No `innerHTML`, no `{@html}`. Tag and attribute names from data come from a list of the app's own (RECIPES, "XSS") |
| PV9 | Cost and depth: no size limit in Boink; the app caps its data. One run-time template compile for each new shape, linear in the nodes. The data is in the page two times for a hydrated page (HTML and flags). The engine's template compiler leaves out an element nested deeper than 512 levels, with a `refused` line in the check build. The server render has no such cap |
| PV10 | Targets: web (browser and server render), Blitz, DVUI, macOS, Android and iOS all take the value form. No target gives a VIEW TARGET error. A dropped handler gives the same check-build line on each target |
| PV11 | Tools: `boink explain` prints one line for each value: the form, the read set and the key (`{@render} value`, `key=`). The language server shows the form, the read set and the key on hover on `{@render`, and completes names in `e` as in a hole |
| PV12 | Errors: RENDER (parse: no expression; `key=` without braces or empty; an option twice; an unknown option; `key=` on R1 to R3; `at` in a component, an item or content), VIEW KEY (PV4), NAME CLASH (4.6), INERT HOLE (PV1). A Roc type error in `e` (for example a `View(Model)` with handlers) is Roc's report at the `{@render}`, with the hint RENDER TYPE |

#### Typed snippet parameters (TS1 to TS7)

A parameter of a snippet may have a Roc type: `{#snippet row(r : Row, depth : U64)}`. Goldens: `tests/boink/snippet_typed` (typed and untyped parameters, a type variable, a constant and an alias) and `snippet_typed_alias` (a typed alias with `bind:`).

| Id | Rule |
|---|---|
| TS1 | A parameter has a Roc type after `:`: builtins, type variables (`List(a)`), types of the `<script>` block, of the model module and of the modules it imports. Each parameter is typed or not, on its own. The parser keeps a type span for each parameter |
| TS2 | Alias and constant are as before: the argument decides. The type is the type of the value: for an alias, the type of the path's value (`value : Str` with the argument `draft`, a `Str` field) |
| TS3 | Each render of a snippet with a typed parameter gets a check function in the generated code (`boink_check_N`). It binds the argument to an annotated name (`boink_arg_N_r : Row`) and Roc checks it. Roc does not compile it, so the output of the body does not change. A mismatch is reported at the argument in the `.boink` file (ARGUMENT TYPE), with a hint that names the parameter and its type at the `{#snippet}`. A render in an `{#await}` part gets no check |
| TS4 | A snippet in a recursive cycle with an untyped parameter is the error SNIPPET TYPE (RS1) |
| TS5 | Hover on a parameter in the body shows its type, or "inferred at each use" when it has none. Hover on the name in `{@render name(` shows the snippet with its parameter types. Completion after `:` in `{#snippet` offers type names: builtins, aliases of the script, nominal types and imported modules. Go to definition does not change. Not built: hover on a parameter in the `{#snippet}` header line, since the server has no hover context there |
| TS6 | `boink explain` prints one line for each snippet with a typed parameter (`snippet <name> parameters ...`) and one line for each of its renders (`render <name> arguments p alias, q constant`). A snippet with no typed parameter prints nothing new |
| TS7 | Errors: SNIPPET TYPE (a `:` with no type, a type that is not Roc type syntax, TS4; a typed parameter on the content of a component slot, since the component gives the type), and ARGUMENT TYPE (TS3). An untyped snippet that is not recursive gives the messages of 0.0.6 |

Cost: `snippet_typed` is 86,760 B in a release build with the types and with the types removed (measured on the op-list app): 0 B.

#### Recursive snippets (RS1 to RS5)

A snippet may render itself. Golden: `tests/boink/snippet_rec_tree` (a tree of `Leaf` and `Dir` with `{#match}` and `{#each}`), `snippet_rec_mutual` (two snippets that render each other, and a third that the cycle renders), error goldens `err_snippet_rec_write`, `err_snippet_rec_untyped` and `err_snippet` (the message of an untyped recursive snippet: SNIPPET TYPE). The view that the cycle builds is the same kind of view as the value form: see "A view built from data (`{@render e}`, PV1 to PV12)" above.

| Id | Rule |
|---|---|
| RS1 | A snippet may render itself, or a cycle of snippets may render each other, when each snippet of the cycle has every parameter typed (TS4) and has none of: a handler, `bind:`, a write, `select=`, a `Ctx` parameter, a `<boink:*>` node, an `{#await}`, a component use. A cycle with one of them is a recursive part with state (4.6b). A snippet that the cycle renders and that is in no cycle is a function too, under the same rules, and its message says that the recursive snippet renders it |
| RS2 | Each snippet of the cycle becomes a Roc function `boink_rec_<name>` with the declared parameter types and the result `View({})`. A render inside the cycle is a call of that function. The first render from outside the cycle is the value form (4.6a): its key entries are its arguments and the names that the cycle reads, by value. `key=` on a render of a snippet in a cycle is the error RENDER |
| RS3 | A cycle that breaks RS1 is a recursive part with state (4.6b). It must keep the rules REC1 to REC12; a rule that it breaks gives the error of that rule, for example REC EDGE |
| RS4 | The data bounds the depth of the recursion. The snippet has no depth limit of its own |
| RS5 | A snippet in no cycle is expanded in place, as TS3 says. Its output is the output of 0.0.6 |

Cost: `snippet_rec_tree` as an app is 108,932 B in a release build (`--opt=size`). The same view as a Roc function, `{@render Tree.view(tree, 0, title)}`, is 107,715 B: the recursive snippet adds 1,217 B. An app with no cycle gets 0 B.

#### Recursive parts with state (REC1 to REC12)

A snippet or a component that renders itself, with state at each level, is a recursive part. Its design is `docs/STATEFUL_RECURSION_DESIGN.md`. Its goldens are `tests/boink/rec_snippet_tree` (the snippet form), `rec_component_tree` (a component that uses itself), `rec_mutual` (two snippets, each with its own edge), `rec_outer_read`, `rec_ctx` and `rec_comp_use`; the error goldens are `err_rec_edge`, `err_rec_arg`, `err_rec_place` and `err_component_cycle`.

The body of the part is one op list and one view function, at any depth. The site is a switch whose branch gives the body again, so the engine compiles the body once for each depth and all nodes of that depth share it (D2). Labels are relative to the node under a named write base (`n:n.kids[]`, D3), so each level has exact paths (`tree.kids[].kids[].open`) and a write in one node calls the holes of that node only (S1, S3).

| Id | Rule |
|---|---|
| REC1 | Each snippet of the part has every parameter typed (TS4). A component has its `Binds` and `Props` types |
| REC2 | One site for each snippet of the part. In a component, the self-use is the one site |
| REC3 | The site is in an `{#each}` over a list path of the node (`n.kids`), or in nested eaches over list paths of the node and of its items. The node argument of the site is the item of the last each. In a mutual cycle, each snippet's site gives the node to the next snippet |
| REC4 | The other arguments of the site are constants: literals, level values (`depth + 1`), the index of an each, a `<script>` function, an outer field (EL1), or a constant that reads the kid. A parameter passed on unchanged, such as `sel` for `sel`, is an alias. A constant that reads a node of the tree (the parent) is REC ARG |
| REC5 | A level may do what an `{#each}` item may do: handlers, `Ctx` handlers, `bind:`, `drop(k)` of an edge item, `{#if}`, `{#each}`, `{#match}`, `{#key}`, `{#await}` of a load, `<boink:*>` nodes, uses of other components, `{@render e}` and other snippets. A use of another component takes the level of its node |
| REC6 | Not in 0.0.8, error REC PLACE, one message for each form: `select=` or `lazy` on the edge each; content or `{#snippet}` slots on a self-use; a self-use or a site in slot content; `drop(n)` of the node parameter; `{@render Mod.view at p}` in the body; `{#await}` of a task in the body, also in a snippet that the body renders (its task and parts would get the depth of the root, not of the level: the form is a component with the `{#await}`, used in the body). A module with a recursive part and a plain view, slots or slot content is REC PLACE too |
| REC7 | Reads as in an item (6.4, EL1). A node reads its node and the paths under it. An outer field (`selected`) may be read: every edge each is then watched, so a write of that field refreshes every node |
| REC8 | Writes through the node (`n.open = x`, `n.kids = ...`, `bind:value={n.name}`) or through outer fields. A write of a field of a node keeps the lists above it |
| REC9 | Depth: a cap of 64 levels, counted from the root render. `boink explain` prints the cap and the depth to which the labels are exact |
| REC10 | At the root render, the node argument of a snippet is a path when the part writes through the node. A constant node with a write is the error of today |
| REC11 | A self-use passes each other bind unchanged (`bind:sel={sel}`). Each value prop is a constant (REC4) |
| REC12 | Each error names the rule that failed (section 9 of the design) |

| Error | When |
|---|---|
| REC EDGE | A snippet of the part has two sites, or a site that is not in an `{#each}` over a list of the node. The message names the snippet and its lines, and the fix: an `{#each}` over a list of the node |
| REC ARG | A constant argument of the site reads a node of the tree, or an argument is not passed on unchanged |
| REC PLACE | A form of REC6, one message for each form |
| COMPONENT CYCLE | Two or more components use each other. The message lists the files and the uses, and says to put them in one file as snippets |

At the cap, the site shows an empty element with the attribute `data-boink-cap`, which names the cap and the place of the site (`depth cap 64 reached at F:L:C`). The explain row has this form: `Tree.boink:5:1  recursive part  n  edge n.kids (1 entry per level), cap 64, exact labels to depth 21`. The language server gives the next level of the site on hover, with the cap, and goes to the snippet or the component file on definition. An app with no recursive part gets none of this (D10).


### 4.7 Subscriptions and tasks (version 3)

A `<boink:...>` element is a subscription: it runs while its block is mounted (a `{#if}` branch, an item). It has no children, static arguments, and one handler `on={|e| ...}`, with the parameter and the statements of 4.5; the parameter (`e`) is the data of the source, `_` when the handler does not read it.

| Element | Core value | The parameter |
|---|---|---|
| `<boink:port name="ping" on={\|e\| ...} />` | `Sub("port", "ping", On("ping", mode, ...))` | the value JS sent (`app.sendPort`). Blitz has one port, the router's `boink.nav`: boink refuses another name for a Blitz app (NV1b, RT5, error SUBSCRIPTION) |
| `<boink:every ms="1000" on={\|e\| ...} />` | `Sub("every", "1000", On("every", ...))` | the time in ms since the Unix epoch |
| `<boink:window event="resize" on={\|e\| ...} />` | `Sub("window", "resize", On("resize", ...))` | the key name of a key event, else "" |
| `<boink:media feature="prefers-color-scheme" on={\|e\| ...} />` | `Sub("media", "prefers-color-scheme\ndark\nlight", On("media", ...))`, as `Html.on_scheme` (DVUI: `Dvui.on_scheme`) | `"dark"` or `"light"` |
| `<boink:media feature="prefers-reduced-motion" on={\|e\| ...} />` | `Sub("media", "prefers-reduced-motion\nreduce\nno-preference", On("media", ...))`, as `Html.on_reduced_motion` (DVUI: `Dvui.on_reduced_motion`) | `"reduce"` or `"no-preference"` |
| `<boink:frame on={\|e\| ...} />` (A9, docs/ANIMATION_DESIGN.md 8.7) | `Sub("frame", "", On("frame", ...))`, as `Html.on_frame`; put it in `{#if v.moving()}` | the frame time in ms, an `F64` (`F64.from_str(ev) ?? 0`: the schema entry's `value`) |
| `<boink:effect run={t} />`, `<boink:effect do={f} />`, with `at`, `key`, `name` | a task node, `Sub("task", ...)`; the writer tokens of 4.8 lead the argument (docs/EFFECT_DESIGN.md 6) | |

The `media` argument is the feature, then its keywords, the default last (`docs/COLOR_SCHEME_DESIGN.md` 5). boink takes the keywords from its feature table (`media_features`, `zig/boink/src/gen.zig`); another feature is the error `SUBSCRIPTION`. The handler runs once when the node mounts, then on each change.

The mode of a handler is inferred as for an element handler (5.6). In an item, the handler writes the item, and its `Ctx` parameter is the item's (4.3). A component has no subscriptions with a `Ctx` handler (version 3).

`<boink:effect>` is the task node since step X2 ( `docs/BOINK_TASK_WRITES.md` 3.2). `<boink:task>` is gone, with no alias. The op stays `Sub("task", ...)`.

### 4.8 The writers of a task: `ctx.at` (step X2)

A task that writes the model gets its writers from the place where it starts, never from its code (`docs/BOINK_TASK_WRITES.md` 3.1). In a handler or a `<boink:effect>`, `ctx.at(...)` names the places (`ctx` is the handler's `Ctx` parameter, 4.5.1; the rules hold for any name); the task gets `io : Io({})` (effects, no model) and its writers (`Writer(T)`, core `Writer`). Each write through a writer wakes only the holes that read its places.

| Form | The task gets |
|---|---|
| `ctx.at(now).run!(clock!)` | `clock! : Io({}), Writer(I64) => Try({}, [Canceled])`: one path with no name gives the writer itself (R4) |
| `ctx.at(hits, busy).run!(\|io, w\| search!(q, io, w))` | `w : { hits : Writer(List(Str)), busy : Writer(Bool) }`: each name is the last name of its path |
| `ctx.at(items: feed.items, ...)` | a name for a path; a nested path writes in place (`{ ..s, feed: { ..s.feed, items: f(s.feed.items) } }`) |
| `ctx.at(..., start: (busy, error))` | a group: `start : Writer({ busy : Bool, error : Str })`, one write and one refresh of both paths |
| `ctx.at(..., model)` | the root writer `model : Writer(Model)`: each write through it writes all (R6, token `>/`) |
| `ctx.at(it.n, it)` in an `{#each}` | paths of the innermost item (the `Ctx` parameter is the item's there, 4.3): writers of `Io(Item)`, which find the item with the env at write time |
| `.latest!(key, t)` | as `.run!`, and a new task with the same key cancels the older one (`Ctx.latest!`) |
| `.first!(key, t)` | as `.run!`, unless a task with the same key runs: then nothing starts (`Ctx.first!`, F4) |

| Lowering | Form |
|---|---|
| The statement | `ctx.at(...).run!(t)` becomes `boink_ctx.run!(boink_at_N(t))` (in an item, `Ctx.zoom(boink_ctx, boink_zoom_K, d).run!(...)`). The task text `t` is copied as any handler text (its template names read the model at the start) |
| The wrapper | `boink_at_N = \|boink_t!\| \|boink_io\| boink_t!(Io.effects(boink_io), writers)`, one top-level definition for each call. Writer `k` is `Writer.of(boink_io, k, Lens.new(read, over))`: a root field uses `boink_over_<field>`, a group a record lens that writes each path in place (`docs/BOINK_TASK_WRITES.md` Y0.6 row 3) |
| The writer tokens | One token for each writer, in index order, absolute: `>/hits`, a group `>/busy+/error`, the root `>/` (X2b's format with root paths, so a scope around the op does not change them). An element handler's tokens follow its labels in the op's `a` (`click busy >/hits >/busy+/error`); its own write labels are then in `a` too (`/` for all, none for a handler that writes nothing), as the host reads `b` only for an event with no labels. A task node's tokens lead its `b` (`>/now name key`). One list for each handler: the writers of a second `ctx.at` in the same handler take the indexes after the first's |
| Own set | A handler or node with writer tokens gives its tasks the empty own set (X2b, Y0b.5): the node's start and the task's end wake nothing |
| `boink explain` | A `writer` row for each writer, with its set (`model` writes all) |

| boink error `PLACE` | When |
|---|---|
| overlapping paths | two paths of one group overlap (`start: (feed, feed.items)`) |
| two paths end in `x` | two paths of one group have the same last name (its record has one field for each) |
| name clash | two writers have one name, or a writer is named `io`; the message gives the `name: path` form |
| not a path, not a place | an argument is not a path, or its root is not a model field, an item or `model` |
| not a path of the item | in an `{#each}`, a path that is not under the innermost item |
| no task | `ctx.at(...)` with no `.run!(t)`, `.latest!(k, t)`, `.first!(k, t)` or `.debounce!(k, ms, f)`, or with no task in it; `ctx.at(...)` in a write |
| `debounce!` | `ctx.at(...).debounce!` with more than one path or group, or without its three arguments; `ctx.debounce!` in a route file, where `f` would be of the root model, which the file cannot name |
| another `Ctx` task | a handler with `ctx.at` that also uses its `Ctx` parameter for another task or a reply (`ctx.run!`, `ctx.after!`, or `ctx` as a value): with the empty own set it would write nothing. The methods with no reply (`log!`, `cancel!`, `navigate!`, `focus!`, ...) are allowed |
| two handlers of one event | two handlers of one event on one element, and one has writers: the host reads the writer list of the first act only (X2b.2 choice 2) |

`ctx.run!(t)` with no `ctx.at` stays: `t : Io(Model) => ...`, the root writer as the only one (R6); its writes have the handler's set ("all" outside a scope). There is no `writes=` attribute.

## 5. Passes

| Pass | In | Out | Errors |
|---|---|---|---|
| P1 split | file bytes | sections: `<script>`, `<script public>`, markup, with offsets | two scripts of one kind, unknown `lang` |
| P2 markup | markup section | node tree with spans | unclosed or mismatched tag, unknown block, `{:else}` outside a block |
| P3 script scan | script sections | top-level names, type aliases, model fields with type text | no model type, model not a record |
| P4 expression scan | each expression | tokens, free names with field paths, binders, `!` names | unbalanced brackets, unclosed string |
| P5 resolve | tree, P3, P4 | each free name bound to a kind (4.4) | name clashes (4.4) |
| P6 analyse | resolved tree | read set of each hole, write set and mode of each handler, outer fields of each `each`, deduplicated holes | write to a non-path, `drop` of a non-item |
| P7 lower | analysed tree | IR (mirror of `View` and `Attr`) with hole and handler tables | none |
| P8 emit | IR, scripts | `Foo.roc` and `Foo.roc.map` | none |
| P9 check (`boink check`) | `roc check` output, maps | the same report with `.boink` locations | |

### 5.1 P1, P2: split and markup

One pass over the bytes. `<script ...>` up to `</script>` is raw text. In markup, `{` starts an expression or a block tag: `{#`, `{:`, `{/`, `{@` are block tags, else an expression. The end of an expression is found by the P4 scanner (balanced brackets and Roc strings), never by the next `}`. Each node keeps its byte span; line and column come from one line table of the file.

```zig
const Node = union(enum) {
    element: struct { tag: Span, attrs: []Attr, kids: []Node },
    text: Span,                       // static, entities decoded at P7
    expr: ExprId,                     // {e}
    if_: struct { arms: []Arm, else_: ?[]Node },
    each: struct { src: ExprId, item: Span, index: ?Span, key: ExprId, body: []Node, else_: ?[]Node },
    key: struct { e: ExprId, as_: ?Span, body: []Node },
    const_: struct { name: Span, e: ExprId },
};
const Attr = struct { name: Span, kind: enum { plain, bind, class, style, on }, mods: Mods, value: Value };
const Value = union(enum) { none, text: Span, expr: ExprId, mixed: []Part };
```

### 5.2 P3: script scan

Every definition of a script starts at the indentation of the first one, else boink reports INDENTATION. boink scans and emits the script without that indentation (`parse.outdent`), which keeps the offset of each other character. It reads only the lines that start a definition: `name :`, `name =`, `name! =`, `Name :`, `Name(a) :`, `Name :=`, `Name ::`, `import`. For the model alias it reads the record type: field names and the type text up to the next top-level `,` or `}`. Nested records give field paths (`settings.theme`). It does not parse Roc bodies: it reads how a function of `<script>` uses its parameters with the scanner of 5.3 (5.5).

### 5.3 P4: expression scanner

A Roc lexer for one expression, no parser:

| Token | Use |
|---|---|
| Lower-case name not after `.` | a name use, or a binder (below) |
| `.name` after a name use | extends its path; `.name(` is a method call and ends the path |
| Upper-case name | tag, type or module: ignored |
| `name!` | an effect: the handler gets a `Ctx` (version 2) |
| `"..."` with `${...}`, `'c'`, numbers, `#` comment | skipped, with `${...}` scanned as an expression |
| `( [ {` and their closers | balance; the end of the expression is the first unbalanced closer or top-level `;` |

| Binder form | Scope |
|---|---|
| `\|a, {b, c}, (d, _)\| body` | to the end of the enclosing bracket group |
| `name =` at the start of a statement in a `{ }` block | to the end of the block |
| names in a `match` arm pattern (before `=>`) | that arm |
| `name:` inside `{ }` | a field label, not a name; `{ name }` and `{ name, }` are uses (puns); `..name` is a use |

A name that is not bound by the expression itself is free. Free names go to P5. The scanner is right when it is conservative: a missed binder makes boink bind a name the expression does not need, which Roc reports as shadowing at the user's text.

### 5.4 P5: resolve

Scopes come from the tree: the root, each `{#each}` body (adds the item, later the index), `{#key as}`, `{@const}`, handler attributes (add the handler's parameters: the event's, then the `Ctx`'s). A free name gets the innermost binding; a name with no binding is left to Roc.

### 5.5 P6: read and write sets

| Use | Path |
|---|---|
| model field `f` | `f`, or `f.a.b` for a field chain |
| item `x` of `{#each p as x}` | `p`, or `p.a` for `x.a`: all items are one path (since W3, `docs/BOINK_WRITES.md`; before, the root field) |
| `xs.f(\|t\| ...)` with `xs` of type `List(...)` in the script (a Model field type, through the script's aliases and the item types of `{#each}`), `f` an item function (`all`, `any`, `keep_if`, `drop_if`, `count_if`, `map`, `find_first`, `find_last`, `find_first_index`, `find_last_index`), and a lambda literal that uses `t` only as `t.a...` | `xs.a` for each field it names (`todos.all(\|t\| t.done)` reads `todos.done`); `t` used whole, or a lambda called on the result: all of `xs` (W3). `keep_if`, `drop_if`, `find_first` and `find_last` return items, which the code past the call can read in full: they narrow only when `.len()` or `.is_empty()` comes directly after the call (`todos.keep_if(\|t\| t.done).len()` reads `todos.done`); else all of `xs` (RS1). A receiver whose type is not a `List(...)` or is not known (a nominal type with a method `any`, a type of another module): all of `xs` (RS2) |
| `model` | everything |
| a name with a token, in a code of the hole, that is not one of its free names (a binder of the same name, or a read that the scan of free names takes for a local); each name of a code with a multi-line string | all of the name (LX2, `accounted` in `gen.zig`). The codes of one attribute, and the constants they use, count as one |
| a name or a field chain that is a whole argument of a call of a `<script>` function (`left(model)`, `left(todos)`, `visible(model, t)`) | the argument's path with each path that the function reads under that parameter (below): with `left = \|m\| m.todos.keep_if(\|t\| !t.done).len()`, `left(model)` reads `todos.done`. The same for the item in the lambda of an item function (`todos.any(\|t\| visible(model, t))`) |
| a name passed to another function, or in a place that the rules below do not cover | the whole path of that name |

What a `<script>` function reads of a parameter (DS1, `scanFns` and `paramReads` in `gen.zig`). A use that the rules do not prove is whole, so a set is never too small:

| Part | Rule |
|---|---|
| Definition | a column-0 `name = \|...\| body` of `<script>`. Its text goes to the next column-0 line that starts a definition (`x =`), an annotation (`x :`), a type (`T :`, `T :=`, `T ::`), an `expect` or an `import`; another column-0 line (`else`, `.concat(...)`, `Str.concat(...)`) is a part of the body |
| Not followed | a text that does not lex (a column-0 local in a block cuts it), a value that is not a lambda, a multi-line string, a name defined two times in the script (also with `=` on the next line), a name that an `import` exposes, a `name!` or a `=>` annotation |
| Parameter | a name, or `{ a, b: c, .. }` with plain names. `..rest`, `.. as rest`, a nested pattern, a tuple, and a parameter with no use: whole |
| Type of a parameter | from the annotation `name : T1, T2 -> R` before the definition (also `{ todos : List(Todo), .. }`). With no annotation, field paths are exact, but an item function reads its whole list |
| Uses | each use of the parameter has a path by this table (`usePaths`). Each token of the parameter's name in the body must be such a use: if not (a lambda with a parameter of the same name), whole |
| Call | the callee touches `(` and is not after `.`, `\|>` or `->` (`k->f(model)` is `f(k, model)`), no lambda is before the argument in the list, and the callee is a `<script>` function: not a template name, not a parameter of the function around, not a local. A function of the template's own `<script public>` (DS4) is followed in the same way, called bare (`{left(model)}`) or as `T.left(model)` with `T` the own module and no `.`, `\|>` or `->` before `T`. Inside `<script public>` a bare call of another of its items is followed. `Other.left(model)` (another module) and `T.p(model)` with `p` in `<script>` read their arguments whole; so does a bare call of a `<script public>` item in a `<script>` body |
| Calls in a body | followed; a recursive call is whole. The paths of a parameter are kept one time each, at most 64: past that, whole |
| `model` in an `{#each}` item or its handlers | permitted as an argument of a followed call that reads fields only: each field is an outer field of the each, but not the field of its own list: the each watches the paths of that list that the call reads (`todos.done`, EL1, 5.5), so a write of them in one item reaches the other items, and a title write does not. Each code that the hole binds with it (the parts of the attribute and of the directives that join with it, the conditions of an `{#if}`, the filter of the each, the constants they read, the other arguments of a snippet) must have no `model` that the scan of free names does not see (LX2). Not in the key of an `{#each}`. Any other `model` in an item is the error MODEL IN AN ITEM; as an argument of a script function that boink could not follow, its message gives the reason (`f` uses `m` whole at Foo.boink:10:21, or `cannot follow f: ...`). The fields that `f(model)` reads in the filter of an each, at the root too, are key fields (5.6) |
| The task of an `{#await}` | no call is followed: the default key keeps its names and values |

The function rules read the script text that boink copies unchanged (`emitCopy`). A step that rewrites script text must compute them on the emitted text. boink scans `<script public>` in the `.boink` source, with the rules of `<script>`. The emitted text has one tab before each line.

`boink explain` has a `function` row for each function that a template call followed, at its definition: `TodoMvc.boink:12:1  function  left  m reads todos.done`. A function of `<script public>` has its qualified name: `TodoMvc.boink:30:1  function  TodoMvc.left  m reads todos.done`. In JSON its kind is `function`, with `params` (`name`, `reads`, and `why` when `reads` is null), or `why` for a function that is not followed. A hole that reads all because of a function says why: ``reads all (`left` uses `m` whole at TodoMvc.boink:12:20)``, ``reads all (cannot follow `left`: recursion)``.

Per hole: its read set. Per handler: the union of the write sets of its leaves, wherever they are in the Roc block (the path left of `=`, the list of a `drop`, the selection of `select`, everything for `model =`). Per run (a maximal run of leaves in one statement group, with only statements that open no group between them, `docs/BOINK_HANDLER_BODIES.md` 3.2): the union of its leaves, for V's arm sets (`docs/BOINK_RUN_WRITES.md` 3.1); `boink explain` and the hover show it as `arm k` (and the base as `rest`) for an act that reports (4.5, boink 0.17.0), and each leaf of a body with more than one as `write`.

Per `{#each}`: its outer fields: fields read or written by any expression in its body whose root is not the root field of its own source. Its watch (EL1): the places that do not go through its item, at the paths of the hole's read set (5.11), that it does not get as outer fields. A place goes through the item of each E when its root is E's item, or an item whose list is (in turn) in E's item. A handler in an item of a read-only each (IT1) that uses its `Ctx` can start a task, and the task writes the root model: the each then watches its whole source. In a route file the `Ctx` is the root's also in an item of a List path: an each watches its own list when such a handler names it (`ctx.at(rows)`).

| Part | Rule |
|---|---|
| Reads | Every read of a hole, flag, key of an inner each, prop, `{@const}`, snippet argument, await task, the source of an inner each, or a component's `state=` that does not go through E: its own list by name (`todos.keep_if(..).len()` reads `todos.done`), an item of an each around it, another path of its root field (`data.filter` in `{#each data.rows}`). A read with no place (a prop, `model` alone) is all |
| Writes | A handler in E's body that writes a place that does not go through E and overlaps E's list: an outer list from an inner item (`todos = ..` in a tag of a todo), the outer item as a whole, the root of E's list (`data = { ..data, .. }`). Not the list of the innermost each itself: there the origin is the list (mode 1) |
| A handler's reads | Not watched: a handler reads the model when it runs |
| `selected` | Of an outer each, in an inner item: the inner each watches the selection field |
| Key | The reads of E's own key are in its keys hole, not watched. A key that reads a place that overlaps E's list (`(Str.inspect((t.id, todos.len())))`) changes with the list: E has no stored mark and no drop self |
| `select=` | A watch is the error SELECT |
| Emitted | With outer fields or a watch, `EachBy(1, keys, "", item)`: its set is the outer fields with the lists around it (as before) and the watch paths. In a component, all |

With neither, `Each`. A read of the own list in an item costs: a write that changes the read path visits every item (a `done` write in 100 items with a `todos.keep_if(..).len()` hole calls 200 holes: each item's `done` hole and its count hole), and a write of another path (a title) visits only its own item (1 call). `boink explain` shows the watch as `{#each} outer reads: todos.done`. Until boink 0.14.1 the watched hole was a fingerprint (`m.f` for one `Str` field, else `Str.inspect((m.f, m.g, ...))`); since C2 (`docs/BOINK_CONSOLIDATE.md`) it is `""`, the host does not call it, and a write that reaches the outer fields refreshes all items.

Deduplication: two holes with the same kind, the same text and the same bindings get one index (golden hole 1).

### 5.6 P6: write mode

The mode is a hint (signals doc 4.6). A wrong hint is a broken promise in the check host, so inference may only choose a hint that is right by construction.

| Handler | Mode |
|---|---|
| `\|shape`, `\|full` given | as given (`\|quiet` is an error since boink 0.14.0) |
| At the root; no written field is an `{#each}` source or read by a keys hole | 0 (`no list` in `boink explain`). Until boink 0.13.0 it was 2 (quiet), the only hint of the view flavor. Its sets miss the keys of every list, so on a host with sets it wakes what quiet woke (docs/BOINK_WRITES.md 3.7, W7) |
| At the root; every statement is `xs = xs.op(args)` with `xs` an `{#each}` source, `op` one of `append`, `prepend`, `concat`, `keep_if`, `drop_if`, `drop_at`, `drop_first`, `drop_last`, `sort_with`, `sort_by`, and `args` not reading `xs` | 4 (shape) |
| At the root, other | 0 (full) |
| In an item; writes only its item or `drop(x)` of it | 0 (origin: the item) |
| In an item; writes its list (`xs = ...` with `xs` its source) | 1 (origin: the list scope) |
| In an item; writes an outer field | 0, and the field joins the outer fields of the `each`, so its write refreshes all items (Q1; a fingerprint until C2) |
| In an item; writes a place outside its item that overlaps the list of an each around it (the outer list or item from an inner item) | 0, and that each watches the place (EL1, 5.5), so its write refreshes all of its items |
| `\|full` in an item; writes the list of its innermost each | 1, as without `\|full` (EL1). Before EL1: 0, and the other items stayed stale |

### 5.7 P7: lowering

The IR has one node kind for each core variant used: `El`, `Text`, `TextOf`, `Show`, `Switch`, `Each`, `EachBy` and attributes `Static`, `Hole(kind)`, `On(event, mode)`. Holes are numbered in document order after deduplication, in four tables: texts (`Str`: text, attribute, property, flag, style, `Show` flag, `Switch` key, fingerprint), keys (`List(Str)`), pure handlers, `Ctx` handlers (version 2).

| Choice | Value |
|---|---|
| Kind of `a={e}` | `value` of `input`, `textarea`, `select`: 12; boolean attribute list: 13; `style:`: 14; else 11 |
| Several handlers of one event on one element | kept in order, as `Html` (golden: two `keydown`) |
| `{#if}` with `n` arms | `Switch` with key hole `if c0 "0" else if c1 "1" ... else "n"` and a branch function on the key |

### 5.8 P8: emit

Layout of `Foo.roc`, in this order (golden):

1. Header: `## Generated by boink from Foo.boink. ...`, `## boink <version>, source hash <Wyhash of the .boink>`. Imports: `core.View`, `core.Attr`, then the `import` lines of the scripts (they must come first in a script), without duplicates.
2. A line `Todo : Foo.Todo` for each type of `<script public>`, then the `<script>`, verbatim from its first line after the imports, but for the known definitions, which move to 3, and `Foo.` before each use of a public name.
3. `Foo :: [].{ ... }`: the known types (`Model : Model`, `Props : Props`), the known definitions of the `<script>`, `<script public>` with one more tab, `view = boink_view`.
4. Helpers `boink_str`, `boink_flag`, `boink_join` (later from a core module `Gen`).
5. For each `{#each}` K (K numbers the eaches in document order): `boink_item_K`, `boink_over_K`, `boink_drop_K` (only those used). Each takes the base `boink_d` and reads `boink_env.get(boink_d + depth)` (`boink_env.get(boink_d)` at depth 0). A nested source reads through the outer accessor: `boink_item_1 = |boink_m, boink_env, boink_d| boink_item_0(boink_m, boink_env, boink_d).tags.get(boink_env.get(boink_d + 1) ?? 0) ?? crash ...`, `boink_over_1 = |boink_m, boink_env, boink_d, f| boink_over_0(boink_m, boink_env, boink_d, |boink_x| { ..boink_x, tags: boink_x.tags.update(...) ?? crash ... })`.
6. For each root field written with its old value: `boink_over_<field> = |boink_m, f| { ..boink_m, field: f(boink_m.field) }` (the lens form that `examples/copies_l3/app.roc` checks for copies).
7. `boink_texts`, `boink_keys`, `boink_acts`: one `match` each, one arm per index, a `# Foo.boink:line:col directive` comment above each arm.
8. `boink_t`, `boink_k`, `boink_on` and `boink_view`.

Arm shapes of holes:

| Template | Arm |
|---|---|
| hole `e` with free names `a`, `x` | `{ a = boink_m.a; x = boink_item_K(boink_m, boink_env, boink_d); boink_str(e) }` (one line each, in order of first use) |

Handler acts (boink 0.16.0, `docs/BOINK_HANDLER_BODIES.md` 3.3): the body becomes `{ var $boink_m = m; <the body>; $boink_m }`. The user's text is copied line by line, indented by its depth, and Roc threads `$boink_m` through the control flow.

| Template | Lowering |
|---|---|
| A template name in copied text (not a leaf) | Read in place on the current model: `$boink_m.f`, `boink_item_K($boink_m, boink_env, boink_d)`, `boink_ev` for the handler's parameter, `boink_ctx` for its `Ctx` parameter (in an item, `Ctx.zoom(...)`); a `{@const}` name is a fresh local read before its statement |
| `f = e`, `e` does not use `f` | `$boink_m = { ..$boink_m, f: e }`, names in `e` read in place |
| `f = e`, `e` uses `f`; `f.a.b = e` | `boink_r1 = $boink_m.g` for each other name of `e`, then `$boink_m = boink_over_f($boink_m, \|f\| e)`; `boink_over_f($boink_m, \|f\| { ..f, a: { ..f.a, b: e } })` |
| `x = e` or `x.a.b = e`, `x` an item | the reads as above, then `$boink_m = boink_over_K($boink_m, boink_env, boink_d, \|x\| e)` (`\|_\|` when `e` does not use `x`) |
| `drop(x)`, `select` | `$boink_m = boink_drop_K($boink_m, boink_env, boink_d)`, `boink_select_K` |
| `model = e` | `$boink_m = e` |
| An edit statement (4.5) | its bound arguments and report lines, then the reassignment; a guarded edit is `if <in range> { report; $boink_m = ... }` |
| An arm (boink 0.17.0, V2) | `$boink_a = $boink_a.bitwise_or(<2^(k+1)>)` before its first leaf; `var $boink_a = 1.U64` first in the act; a pure act ends with `($boink_m, $boink_a)`, an act with a `Ctx` with `Ctx.edit!(boink_ctx, "arm", $boink_a.to_str())` (4.5) |
| Writes to fields of one item, one after the other | One `boink_over_K` with one record update (4.5, 2f) |

The `boink_r` locals are fresh for each act (`boink_r1`, `boink_r2`, ...), so a read in a nested block shadows nothing.

A read inside a lambda of a handler is such a local too, before the statement of the lambda: `ctx.run!(|io, w| save!(form.name, io, w))` gives `boink_r1 = $boink_m.form.name`. Roc refuses a `var` in a lambda (from nightly 12-27 on). The local has only the field path that the lambda reads, so a task that waits does not hold the model, and the next write changes the model's lists in place. The lambda gets the value at its statement, not a later one. The condition of a `while` is the one place with no line before it that runs each time: a lambda there that reads the model is the error WHILE READ. The unit tests of boink refuse any generated lambda that reads a `var` (`Gen.capturedVar`).

Rules that keep writes in place (signals doc 4.8):

| Rule | Why |
|---|---|
| A closure passed to `boink_over_*` never captures the model; the values it needs are read into `boink_r` locals right before the leaf | A capture holds the model, so the write copies |
| The written name is never read into a local before its own write | A second reference to the part makes the write copy |
| A write whose expression uses `model` | It must capture the model: boink warns `write copies the model` |

Output is deterministic and uses tabs. The code boink writes does not change under `roc fmt` (checked 2026-11-21); copied user text keeps its own format, with its indentation set by its depth. Under `var $boink_m` writes stay in place, also in a loop (`docs/BOINK_HANDLER_BODIES.md` 8.3).

### 5.9 Line map and P9

`Foo.roc.map` (map v2, `zig/boink/src/srcmap.zig`) starts with `# source Foo.boink`, the name of the source file in the directory of the template. Then it has one line per copied run: generated line and column, source line and column, length. Script lines map one to one (the type block: column minus one tab). Other lines that start with `#` are comments.

| Line | Form | Meaning |
|---|---|---|
| Header | `# source Post.md` | The source file of the map. A map with no header (version 1, before PL1) names the template of the module |
| Run | `gen_line gen_col src_line src_col len` | `len` bytes copied from the source: each column in the run maps to the same offset in the source |
| Anchor | `a gen_line gen_col src_line src_col` | Text that the writer made (a plugin's expansion of an escape). A position that no run covers maps to the last anchor at or before it, on its line or on an earlier line. boink's own maps have no anchors: code that boink wrote has a `# Foo.boink:line:col what` comment |

Lines and columns are 1-based. A column counts bytes; a tab is one column.

A file that a plugin claims (`Post.md`, `zig/boink/src/plugin.zig`) goes through the plugin before boink compiles it. The plugin gives `.boink` text and a map v2 from that text to the file (the upstream map). boink writes the text to the staged copy as `.boink/<app>/Post.boink` and compiles it with the upstream map:

| Output | Through the upstream map |
|---|---|
| `Post.roc.map` | Header `# source Post.md`. Each run is split where the upstream runs break (`srcmap.zig` `through`); a piece that the plugin wrote maps from its anchor; a piece with neither is dropped |
| `# file:line:col what` comments, the script headers, the `Do not edit` line | Name `Post.md` and its lines. A place that the upstream map does not cover stays at `Post.boink` |
| boink's messages and the post-compile checks (component uses, KT4 ids, content, ARIA) | At `Post.md:line:col` with the line of `Post.md`, then one line: ``The plugin `md` made this text: it is at .boink/app/Post.boink:line:col of its output.`` Text with no place in `Post.md`: at `Post.boink`, with a line that says the plugin wrote it |
| The plugin's own diagnostics | At `Post.md:line:col`, in the same form, with ``The plugin `md` reports this.`` |
| roc's report (P9) | No change: the map of `Post.roc` names `Post.md`, so `translate` shows the line of `Post.md` |

A plugin claims files by extension; one plugin owns an extension, and no plugin claims `.boink`, `.roc` or `.map`. A claimed file and a `.boink` file of the same module name stop the build.

`boink check|build|test|run app.roc` (section 6) runs roc on the staged copy of the app and rewrites its report, header by header (`── ✗ title ──── path:line:col`, the dashes adjusted so the line keeps its width):

| Location in the report | Becomes |
|---|---|
| Copied user text of a generated module (a map entry) | `Foo.boink:line:col`; roc's excerpt of the generated line and its carets are replaced by the template line and carets at the mapped column |
| Code boink wrote (no map entry) under a `# Foo.boink:line:col what` comment of the same definition | `Foo.boink:line:col` of that comment with the template line and a caret, then `boink wrote the code below for this \`what\` (.boink/app/Foo.roc:l:c):` and roc's message with its excerpt of the generated code. Example: `bind:checked={job.title}` reports both the hole (`boink_flag` wants a `Bool`) and the field update boink wrote for the change event |
| Code boink wrote with no such comment | stays at the staged file, with a sentence that it is code boink wrote (a boink bug, or an error the template caused there) |
| A copied `.roc` module of the app, and the summary line | the user's file, same line and column (the copy keeps the lines) |
| Any other mention of the staged directory | the app directory |

The golden case `check_map` (section 8) checks one report of each kind.

### 5.9a Plugins

A plugin gives boink a source format that boink does not read itself (`Post.md`), or a module that has no file (`Routes`). Its output is `.boink` text, which boink compiles as in 5.9, or the text of a Roc module. It can also make assets and Roc modules from the bytes of files (`emit`). The design is `.tmp/design/pl1-plugins.md`; the code is `zig/boink/src/plugin.zig` (the table and the protocol), `runner.zig` (the runner, Exe plugins, `boink plugin pin`), `main.zig` (stage, cache, virtual modules), `plugin_emit.zig` (batches, assets, tools), `plugin_diag.zig` (messages) and `dev.zig` (the watch).

`Build.roc` in the app directory declares the plugins. It is a Roc app on the boink plugin platform (`platforms/plugin`, API `packages/plugin/BoinkPlugin.roc`) with one export, `plugins : List(Use)`, in hook order:

| Entry | Kind | Runs as |
|---|---|---|
| `BoinkPlugin.use(P.plugin, options)` | Roc plugin, a package (a path or a URL) | Inside the runner: boink builds `Build.roc` with roc into `.boink/<app>/runner/<key>/runner`. The key holds `Build.roc`, the roc and boink versions, the hash of the boink executable, the target, the `.roc` files of each path package that the build imports, directly or not, their `import "file"` files and the app's modules that `Build.roc` imports. Pure hooks: no files, no network, no processes |
| `Exe({ name, path, sha256, options })` | A program of the project | Its own process. boink checks the file against `sha256` (PLUGIN PIN), starts it in `.boink/<app>/` with an environment of `PATH` and `BOINK_*` only, and sends `options` as a JSON object (text) in `configure` |
| `Builtin({ name, options })` | A plugin in boink | Refused with PLUGIN KIND: boink has no built-in plugins |

Protocol (version 2): one JSON object per line on stdin and stdout, the same for the runner and an Exe plugin. A line with `"blobs":[LEN, ..]` has the raw bytes of each blob after it, with nothing between them.

| Request | Reply |
|---|---|
| `{"op":"configure","boink","schema","host","options"}` | `{"ok":true,"plugins":[{"name","version","claims":[".md"],"virtual":["Routes"],"folders":["content"],"sources":{"folders":["art"],"extensions":[".glb"],"split":"folders"},"tools":[{"name","path","sha256"}],"hooks":{"needs":true,"emit":true,"join":true}}]}` (`folders`, `sources`, `tools` and `hooks` are optional; `split` is `whole`, `folders` or `files`; an Exe plugin lists one), or `{"ok":false,"plugin","error"}` |
| `{"op":"transform","plugin","file","text","deps":[{"path","text"}]}` | `{"ok":true,"kind":"boink","text","runs":"<map v2>","deps":["a.txt"],"diags":[]}` (`kind`: `boink` or `roc`), or `{"ok":false,"diags":[{"line","col","title","text","severity","file"}]}` (`severity`: `error`, also when left out, or `warning`; `file`: a path from the app directory, else the claimed file) |
| `{"op":"load","plugin","name"}` | As `transform`, for the virtual module `name` |
| `{"op":"update","plugin","paths":["Post.md"]}` | `{"ok":true,"modules":["Routes"]}` |
| `{"op":"needs","plugin","name","files":["art/a.glb"],"blobs"}` and the bytes of the files | `{"ok":true,"ops":[{"tool","args"}],"blobs"}` and the input of each run |
| `{"op":"emit"}` with the fields of `needs`; the blobs are the files, then the output of each run | `{"ok":true,"files":["yard.pack"],"modules":[{"name","text"}],"facts":"","diags":[],"blobs"}` and the bytes of the files |
| `{"op":"join","plugin","facts":[{"name","facts"}]}` | As `emit` |
| `{"op":"finish"}` | `{"ok":true}`, then the process ends |

Each request has a time limit (10 s; 120 s for `needs`, `emit` and `join`; `BOINK_PLUGIN_TIMEOUT_MS` sets both) and an output limit (64 MiB; 512 MiB for these three). At a limit boink stops the process by its PID (PLUGIN LIMIT). The runner also has a memory limit. A crash is PLUGIN CRASH; a reply that is not a reply is PLUGIN RUNNER; `Err(text)` from `configure` is PLUGIN CONFIG at the plugin's line of `Build.roc`; roc's errors in `Build.roc` or a plugin are roc's report as it is.

| Item | Rule |
|---|---|
| Stage order | The batches of `emit` and `join`; then `update` of each plugin with the claimed files whose input changed since the last run (`.boink/<app>/plugins/<name>/<file>.key`); then `transform` of each claimed file; then `load` of each virtual module |
| Folders | A plugin claims the files beside `app.roc`. `folders` (optional) names directories of the app where its claims hold too, with their subdirectories (`folders.zig`). The path from the app directory is the name of such a file in requests, maps, messages and `update`; the module name is the path in the folder in PascalCase. In the names of the records its `/` is `%2F` |
| Virtual module | `load` gives its text; boink writes `.boink/<app>/<Name>.boink` and compiles it. Its messages name that file (it has no source). A virtual module with the name of a file module stops the build |
| Roc output | The text is the module, with `../../` before the paths of its `import "file"` lines. Roc's errors go through the map, a run first and then an anchor. A place with no source stays at the staged file, with the name of the plugin. A module name that the app or another plugin has stops the build |
| Batches (`plugin_emit.zig`) | The key of a batch has the plugin's name, version and code and the path and hash of each file. A hash is read from the store while size, times and inode of the file are the same. The record of a batch holds its modules, facts, warnings and the hash of each asset; an asset that is not as boink wrote it makes the batch run again |
| Tools | `PROGRAM ARGS.. IN OUT` in the staged directory, with the environment of an Exe plugin, one for each processor at a time. The output is kept in `.boink/plugin-ops/<key>` (the tool's `sha256`, the arguments, the input), shared by the copies of the app. The tool `boink-pack` needs no program: the host of the plugin runner has the encoders of asset packs (hostlib/pack/tool.zig), and boink starts one more runner for each processor. Its key has the version of the encoders in place of the `sha256`. The tool `boink-sound` is a program of the release (zig/boink/src/sound_tool.zig): boink takes the one beside itself, or downloads it once into its cache, and runs it only with the `sha256` in hostlib/opus/pins.zon |
| Transform cache | `.boink/<app>/plugins/<name>/<key>` holds the reply. Key: the plugin's name, version and code (runner key, or `sha256` and options), the schema, the file name and bytes, and the bytes of each dependency that the last run named (`<file>.deps`). The plugin gets these bytes in `Input.deps`. A plugin with no version is never cached; a module that `update` named is made again |
| Plugin paths | The file imports of each package of the plugin runner stay in that package's directory (docs/design/plugin-imports-design.md). Dependencies, the file imports of the module that the plugin's text makes, claimed files and the plugin's name stay in the app directory, also after links are followed. A plugin names no hidden file or directory, `.boink/node_modules/` in the app aside (`zig/boink/src/plugin_path.zig`; `roots` there is the one place for other roots). A path through a link of pnpm can name the files of that package below `node_modules/.pnpm/` |
| `--no-plugins` | No plugin runs. A file that a plugin claims (by `.boink/<app>/plugins/claims`, the claims of the last run with plugins) fails |
| `--verify-plugins` | Each transform, load, batch and join runs two times with no cache; different outputs fail the build |
| `boink plugin pin [app.roc]` | Writes the `sha256` of each `Exe` file and each tool (a record with `path` and `sha256`) into `Build.roc` |
| `boink emit --app=app.roc Post.md` | The module of a claimed file, made as `boink build` makes it |

Dev mode (12.1): a claimed file and each file in a `.deps` record count as templates. A change there is level 2 when the code of the new module is the same (`boink emit --app=`), else a build. `Build.roc`, the `.roc` files of a path plugin an `Exe` file and a tool count as code, and so do the files of the source directories: a change there is a build, which makes a new runner (level 1).

The markdown plugin (`plugins/markdown`, design `.tmp/design/pl2-markdown.md`) is a Roc plugin that claims `.md` files. It writes `.boink` text, so boink makes the read and write sets, runs all the template checks and tells errors at the `.md` file:

| Part | Rule |
|---|---|
| Blocks and inlines | CommonMark 0.31.2 (`Block.roc`, `Inline.roc`; `tests/plugin/markdown/Spec.roc` runs the spec's examples, which `spec.sh` downloads with a pinned sha256) and GFM pipe tables. The blocks go in one `<article>` root |
| Holes | With `holes: Bool.True`: `{e}` in text, a link destination and a tag is a hole; a line that starts with `{#`, `{:`, `{/` or `{@` is a block line; `\{` is a brace. Code spans and code blocks have no holes |
| Scripts | `<script lang="roc">` and `<script public lang="roc">` blocks go before the `<article>`, as they are. With no instance script, the plugin writes `<script lang="roc" component>` with `Binds : {}` |
| Front matter | `Front.roc`: a YAML subset (strings, `true`/`false`, integers, decimals, lists of strings) between `---` lines at the start. Its fields are `meta : { ... }` and `meta = { ... }` in `<script public>` (the user's, or one the plugin writes). Any other form is FRONT MATTER at its line |
| Heading ids | The slug of the text (ASCII letters in lower case; digits, `-`, `_` kept; space as `-`; other ASCII left out; other UTF-8 kept), `-1`, `-2` for a slug used before; `{#name}` at the end sets the id; a heading with a hole gets none |
| Map | Copied text is a run of the map; written tags are anchors at their source. Runs break at escapes and character references |
| Code blocks | `<pre><code class="language-X">`, with no highlight |

### 5.10 The op list (M4, release-ops flavor)

Each generated module also exports `ops`, the view as template ops (`Template(Model)`, a list of `Template.Op` in pre-order). A component exports `ops = |boink_step, boink_props, cx, st, settle!| ...`, a list for its parent. Since AW6.3a the parent gives the component the settle of its own `ops` (`Tag.ops(..., boink_cx, boink_st, boink_settle!)`); a component in which nothing settles (no await, no component) names it `_boink_settle!` (docs/BOINK_TASK_WRITES.md "AW6.3a result"). `Template.lower` makes the same list at run time from the `View`. The flavor `release-ops` of the platform takes `ops` from the app in place of `Template.lower(view)`, and has no static render, so the `View` tree is not built in it. `scripts/roc-build-app.sh <roc> <opt> <app> <out> release-ops` makes the flavor (`platforms/web/release-ops.roc`) from `release.roc`. The app root exposes `ops = Foo.ops` (the other flavors ignore it). The check host keeps `Template.lower(view)`, because the render law needs the `View`.

Since boink 0.14.0 (W7) the op list is the only way a template app is built: `scripts/roc-build-app.sh` builds an app directory with `.boink` files on `ops` (check host) when no flavor is given and on `release-ops` for `release` (so `zig build apps`, `e2e-web` and `scripts/boink-e2e.sh` all run the op list). The view flavor (`Template.lower(view)` of the template's `View`, no labels) is gone. The `View` stays for three uses: the render law of the check host (`Law.render(view, model)`), the test-only baseline `release-nosets` of `scripts/boink-ops-diff.sh` (it compares the DOM of the op list with that of `Template.lower(view)` over the steps), and the `roc test` of the golden cases below. A template app has no static render in a release build, so it cannot use a `<!--ssr-->` page (`scripts/prerender.mjs`); no template example has one. Not done: the release bundles (`scripts/release.sh`) have no `ops` flavor of the platform, so a template app built against a bundle URL still gets `Template.lower(view)`, and since boink 0.14.0 it has no quiet hint there.

| Part | Form |
|---|---|
| Specs | `boink_spec_K : List({ c, n, a, b, i, j })`: constant lists of plain records, one for the root (`K` 0) and one for each switch branch. `c` the op code, `n`, `a`, `b` as in `Template.Op`, `i` the hole, keys or handler number, `j` the watched hole of an each, the branch table of a switch, or 1 for a handler with a `Ctx`. 100: the ops of a component, 101: a plain view (`Template.lower` at run time, its gate numbers moved) |
| Loop | `boink_list` maps each spec to an op: `boink_op` adds the boxed functions by index (`boink_tb`, `boink_kb`, `boink_ab`, and the `Ctx` handler box) and the stubs (`boink_stubs`, made one time for each list) |
| Branches | `boink_branch(table, key)` gives the spec list of a switch branch; the branch box runs the loop on it when the host asks for the key. A task node under a key gets its argument `"name ${key}"` there |
| `table` | runs of rows in a `tbody`, as `View.el` does |

Measured forms (release platform, `--opt=speed`, bytes):

| Form | TodoMVC | jsbench | stress |
|---|---|---|---|
| release (`Template.lower(view)`) | 120,915 | 81,635 | 142,763 |
| one op record built in code for each op | 127,202 | 99,223 | 178,420 |
| specs as one string, decoded at run time | 110,594 | 81,496 | 145,298 |
| specs as constant records, one call site for each table, no `View` (now) | 106,287 | 77,251 | 139,735 |
| L3 (hand-written) | 142,028 | 80,389 | 178,817 |

Findings: an op built in code costs about 250 bytes (a record and four stub boxes). A string decoded at run time is static data, but `Str.split_on` and its helpers cost about 4 KB, and Roc evaluates `decode(constant)` at compile time and builds the result in code anyway, unless the call depends on an argument. With three call sites of `boink_texts` (text, watched and switch holes), LLVM inlined the whole match three times (7 KB in jsbench); one box function for each table fixed it. The `View` tree is built for the static render even in a release build (the release `Law.render` ignores it, but the call keeps it); the flavor drops the call.

Check: `scripts/boink-ops-diff.sh <roc> <opt> <port>` builds the three template apps in both release flavors, runs the same steps on both (TodoMVC 12, jsbench 10, stress 363: seeded random clicks, port messages, effects, a task) and compares the DOM and the host counters (DOM ops, write bytes) after each step; hole calls may only fall (5.11). Run of 2026-11-21: all equal.

With the sets (5.11) and the sets host, release-ops is 107,285 (TodoMVC), 78,227 (jsbench, under L3's 80,367) and 143,305 (stress). After M5 of the desktop work the release-ops baseline moved: boink 0.3.0 (the table above) now gives stress 142,021. The golden cases with an `app.roc` (`features`, `m2`, `m3`) also check in `roc test` that `Foo.ops` gives the ops of `Template.lower(view)`: codes, counts, texts, and the switch branches for some keys; `m2` covers components and a plain view.

### 5.11 Read and write sets (M4)

boink knows which root fields each hole reads and each handler writes, so it states them to the host, and a hole that reads no written field is not called (the Svelte 5 direction: a write reaches only its readers).

| Part | Form |
|---|---|
| Bits | since boink 0.10.0 (W3) a path of the model (5.5) gets bit `k` in order of first use (`pathBit`), up to 64; past that a path takes its root field's bit, or all. Before (0.9.0 and M4): field `k` of the model record was bit `k` |
| Read set of a hole | the fields its bindings read (an item: the path of its list, through outer items; an index: the index path of its list, `rows#`, IX1; the selected key: the list and the selection field; a snippet path argument: its place; a `{@const}`: what its code reads), but not the lists of the eaches around it (AW13): an item reads with the env, which moves only when the list's structure changes, and the keyed reconcile keeps the item behind it, so `{row.n}` reads `rows.n` and a whole item `rows`. `{i}` reads `rows#`, and the each's index mark refreshes it when the items shift. The keys, `select=`, `each_with`, `{:else}`, `{@render}` and component props keep the lists around them. A binding of `model` or a prop: all. In a component (AW14b) a hole reads the paths of its state, relative (`n`, `tags.name`), which the engine joins to the use's write base; a prop, `model` alone and an index read are all, the label scope of the use's place |
| Index read (IX1) | `{#each rows as row, i (row.id)}`: a hole, show, switch, await key or component prop that reads `i` reads the index path `rows#` (`rows.tags#` for an inner list), a path of its own bit that no write path overlaps. Its each gets the index mark, a label scope right before the stored mark (or the each): `# /rows#` (op 7 `n` 1 in the op list, `boink_scope("# /rows#", ...)` in a view), plus ` ^` when its items read the index of an each around it (`# ^` alone on an inner each whose items read only the outer index). The host refreshes the index holes of each item whose index changed (a drop self, an edit report, a full or shape reconcile; `hostlib/engine` `refreshMoved`), with the mask narrowed to the index bit. A handler that reads `i` gives no mark (it reads the env when it runs). Over a part value no mark (the list never shifts); in a component the mark is `# /` (all). Past 64 paths the index path reads all (not its root field's bit). `boink explain` prints `reads rows#`, and a note on the keys row of a marked each. Tests: gen unit test "index read (IX1)", goldens `window`, `m2`, `target_dvui_await_item`, `examples/dvui/index`, `examples/index` |
| Each | the keys hole reads its list and what the key expression reads; the watched hole (`select=`, outer fields) its fields, and the paths of the places it watches (EL1, 5.5) |
| Write set of a handler | the paths of the places its statements write (`x = ...`, `t.draft = v` in an item: `todos.draft`; `drop`: the list; `select`: the selection field); `model = ...`: all; in a component (AW14), the paths of its own state (`model = ...` there: every field), as relative labels that the engine joins to the write base of each use (`docs/BOINK_WRITES.md`, write base). Effects write nothing now; their replies and task writes have all (no label scope around a template handler), except the writes through the writers of `ctx.at` (4.8), which have their writer's set |
| Drop self | since boink 0.11.0 (W4, `docs/BOINK_WRITES.md` 3.3): a handler whose statements only `drop(x)` the item of the innermost `{#each}` over a path (not `.keep_if`), also under `if`, has `n` 1 in its op (mode bit 8 in the view flavor), and the keys hole of a stored list reads a range (`boink_range`): the host reads one key after the drop, not the list |
| Stored mark and edit reports | since boink 0.12.0 (W5, `docs/BOINK_WRITES.md` 3.4): an `{#each}` over a model field (a path with no `.keep_if`, at depth 0, not in a component) whose keys hole reads only that field has the stored mark before its op: a label scope whose labels are `=` (op 7, `n` 1, `a` "="). A handler whose writes of a list are all edit statements (4.5) reports them and has `=list` among its labels in `a`; the host then applies the reports to the stored each (mounts the new items by a range, frees, moves, refreshes the named ones), with no keys call. Not an inner each: its keys read the lists around it, and the host matches a report to an each by the keys' read set, so an edit of the outer list would reach each inner list. Measured on `examples/jsbench` (check host with sets, `--opt=speed`): swap 2 calls -> 0 (no keys call, the selected key hole is not woken; allocations 2 / 12,056 bytes -> 1 / 48), append 2,000 keys -> 1,000 (one range call) and 3,002 calls -> 3,001 (94,148 bytes allocated, 154,132 before); "update every 10th" was not an edit statement then (1,000 keys, 3,002 calls); since PF4 it is `rows = rows.map_with_index(...)`, a `patch` report: 0 keys, 100 calls (the label hole of the 100 changed rows). Without sets the counts do not change (the reports are dropped). A mutant that reports `append 0` in place of each edit leaves the swapped rows stale (`jsbench_l3_test`: Swap "2,999") |
| A component or plain view | a label scope (op 7, `n` 1) around its ops (W3): the path of its place, the lists around it, and, for a component, the paths its props read (its holes may show them). Its use gives a write base too (AW14 D2, op 7 `n` 0). A component used inside a component gets no label scope |
| A hole in a component (AW14b) | Its template has a label table of the relative paths of its state (op 7 `n` 2, as every template; its branch templates too) and its holes have masks over it: the engine resolves each name under the use's write base (rule R), so `{n}` of the use at `rows[].c` reads `rows[].c.n`, and a write of another use, of `title` or of `rows[].c.k` does not call it. A hole that reads all (a prop, `model`, an index) has `""`: the label scope of the use's place, so a write of a prop or of the use's state calls it. In the view lowering (DVUI) and in part views the same as relative scopes (`boink_scope("n", ...)`), `/@part` for a part node that reads only part values, and the nesting rule: a node that holds a node that reads all gets no narrowed scope (a scope is a subtree, and `""` in it is that scope; a switch branch and an await part count, LC1b bounds them). A component with no hole that names a path has no table. `boink explain`: `reads n` |
| Subscription | its write set in `n` (bits 4 and up, with bit 3) when it fits in 28 bits; else a label scope of its paths around the op and its mode alone in `n` (W3). A keyed task (`<boink:effect key=...>`) keeps "all" then. A task node with writer tokens (4.8) has its writer list as its set, whatever `n` says |
| In the op | `b` of the hole, each, switch and handler ops, as decimal numbers split by a space; "" for all (`Template.Op` doc in packages/core/Template.roc) |
| Arm sets | since boink 0.17.0 (V2, `docs/BOINK_RUN_WRITES.md` 3, 15): a handler op with arms has `#b<base>` and `#<mask>` for each arm after token 0 (the static set), and its act reports the mask of the arms that ran (`arm <mask>`, kind 10, 4.5). The engine (V1) joins the base and the arms that ran in place of the static set; without the base report, or on a host that does not know `#` (DVUI, `TestHost`), the static set. The view lowering (DVUI) has no tokens and no reports |

A module whose op lists have no label table (it names no path, or its holes read only all or nothing) has no mask to put around a set: gen.zig `setsLit` writes the empty text `""` (the scope, the set the engine takes there) in place of a mask such as `"0"`, so a template that is only a static `<boink:title>` or `<boink:leave when={Bool.True}>` passes the check-host label-table law.

Since boink 0.9.0 (`docs/BOINK_WRITES.md` W1) a mask is over a label table: op 7 with `n` 2 (`a: boink_labels`, the root fields in bit order) around the root of each template, and the host interns the named paths of the app, so a bit in the host is a path, not a field index. The host (`hostlib/engine`, comptime option `sets`): after a handler or a subscription, `DEPS` is its write set (all after a reply or a task write; a subscription has its handler's set and mode in the op's `n` since the perf pass, E2). A hole, show flag or switch key whose read set misses `DEPS` is not called (its block's children still refresh), a watched hole is not called, and an each whose keys miss `DEPS` refreshes as after a quiet write (no keys call, only the hot and the selected items). Mount calls every hole. With the debug check, an update that skipped a hole is verified like a quiet one, and a stale cell is reported as a broken promise: `read set: after the "input" handler, whose write set the template states, a hole changed from ...`.

Only two hosts read the sets: build.zig makes `targets/sets/` (check) and `targets/sets-release/` (release) next to the four others, and the `ops` and `release-ops` flavors of scripts/roc-build-app.sh link them. In the other hosts the sets are zero-size and the code is compiled out: the L3 jsbench release build is 80,367 bytes (80,389 before). Cost in the sets host: 1,458 bytes of host code (release host 78,017, sets-release host 79,475); the sets in the specs, about 50 bytes for stress.

Measured (release vs release-ops, `scripts/boink-ops-diff.sh`, same DOM, DOM ops and write bytes after each step; hole calls summed over the steps):

| App | Steps | Hole calls, release | release-ops | |
|---|---|---|---|---|
| TodoMVC | 12 | 229 | 172 | -25% |
| jsbench | 10 | 12,027 | 12,020 | create and append dominate; a select calls 3 holes, not 7 |
| stress | 363 | 6,236 | 4,387 | -30% |

For editors, `zig/boink/src/scope.zig` gives the rules of 4.4 as data: `scopeAt(a, src, nodes, offset)` (the template names in scope at a point, innermost last) and `componentsUsed` (the component tags of a template). `boink explain` checks that they agree with the generator at every hole and handler and for every component it lowers (error SCOPE CHECK, a boink bug). Since boink 0.12.0 a `Use` also has its element (`el`), and `checkUses(a, src, nodes, comps)` checks each use against the `Props` of its component (`comps`: a name and its fields, `componentProps` of the sibling `Tag.boink`): a prop the use does not give is an error at the tag, an attribute that is not a prop (other than `state`) a warning at its name, both titled COMPONENT PROP (`UseDiag`: the use, the severity, the source range, the prop, the sentence). boink runs it for every template it compiles from a file (`emit`, `gen`, `explain`, and `check`, `build`, `test`, `run` through the staged copy), reading the siblings from the template's directory; an error stops the build before roc, which would report the missing field at the generated code. Golden: `tests/boink/err_component_props`.

`boink explain Foo.boink` (W3) prints each hole, keys hole, handler and label scope of the file with its `Foo.boink:line:col`, its labels (what a hole reads, what a handler writes and its write mode, what a component or plain view reads and writes at its place), and why a set is all; `--json` gives the same as a list of `{file, line, col, kind, what, reads|writes|labels, why}` (the language server's hover). On the name of a script function in `<script>` or `<script public>` the hover gives its `function` row: `m` reads `todos.done`. Goldens: `tests/boink/todomvc/TodoMvc.explain.txt`, `tests/boink/m2/Shop.explain.json`, `Counter.explain.txt`.

Checks: `scripts/boink-e2e.sh <roc> <opt> <port>` runs the browser tests on the `ops` flavor (the only one since W7; the counts above are now the tests' defaults or its exports) (the check host with sets; `JSBENCH_SELECT_CALLS=3`, `OUTER_NOTE_CALLS=2`): 18 of 18 passed then (17 before `tests/e2e/outer_test.roc`, 8.1 E7); 22 of 22 since V3c, with `key_calls_test.roc` (`TODOMVC_KEY_CALLS`) and `calc_test.roc`, which compare the hole calls of each key with arm sets, and the stress fuzz runs under the debug check. A mutant whose holes all claim to read only field 0 fails all 17 (broken promises and stale DOM). The hostlib unit test `read and write sets` covers the decoding.

### 5.12 Derived values: an `{#each}` over a derived index list (M4)

`{#each todos.keep_if(|t| visible(filter, t)) as todo (todo.id)}` lists the items of `todos` that `f` keeps, in source order. The list is derived, but the items are source items: a handler in an item writes its element of `todos` (`todo = ...`, `drop(todo)`), and an item reads only its element.

| Part | Form |
|---|---|
| Keys hole | `todos.fold_with_index([], \|acc, todo, at\| if f(todo) acc.append("\u(01)${at} " ++ key) else acc)`: an indexed key, the source index and the key |
| Storage | the host: each item block keeps its source index (`hostlib/engine` `splitKey`), and the item's env entry is that index, not its place in the list. The item accessors are the ones of a plain each (`todos.get(env[d])`), O(1). `View.render` (`View.item_at`) and TestHost read the keys the same way, so the render law and the expects agree |
| Reads | the keys hole reads the source and the fields `f` reads (also its read set, 5.11); those fields are key fields, so a write to them (the filter) is a full write that calls the keys, not a quiet one |
| `{:else}` | shown when `f` keeps no item |
| Not allowed | an index (`as x, i`): it would be the source index. The error says how to number the kept items: iterate them (5.12a) |

Why the host: the alternative, the derived list in a field of the model, needs the field in the user's `Model` type and `init!`, and a recompute after each write boink does not see (replies, task writes). Recomputing the list in each item accessor is O(n) for each item. In the host, the list is computed once for each refresh that may change it (the keys call), and the indexes live where the host keeps the items anyway.

A scalar derived value is a function of the `<script>` that the holes call: `left : Model -> U64`, `left = |m| m.todos.keep_if(|t| !t.done).len()`, `{left(model)}`. boink reads what the function reads (5.5), so each hole that calls it is called after a write to a field the function reads, not after any other. `{@const}` is not for this: it stands only in a block (4.4, `CONST PLACE`). The call is recomputed by each hole that makes it; a host cache needs a slot of the value's type in `Template.Call`, a change to every host's call layout (web, desktop, dvui); not done.

Costs: the indexed keys in the engine, 336 bytes in every web host (L3 jsbench release 80,367 -> 80,703). TodoMVC with `keep_if`: release 123,026 (121,263 with the `{#if}` template and the same host), release-ops 109,841. The fold with indexed keys costs more code than a flag hole and an `EachBy` watched hole. Hole calls over the 12 steps of `scripts/boink-ops-diff.sh`: 229 -> 200 (release), 172 -> 149 (release-ops); an add calls 15 holes (17 before).

E4 (docs/BOINK_SIGNALS.md 8.1) stays: a toggle of one todo still runs the filter over the list (the keys call), O(n) predicate calls; the item blocks, their holes and the DOM are only touched for the changed item.

### 5.12a An `{#each}` over any value with `iter`, and patterns (IT1)

`{#each SRC as PAT[, i] (KEY)[ select={f}][ lazy][ onrange={h}]}` means `for (i, PAT) in SRC.iter().with_index()`. `i : U64` always; boink gives it no other meaning.

| Part | Rule |
|---|---|
| `PAT` | A name, a tuple `(id, u)` or a record `{ name, age: years, .. }`, nested. A record pattern follows Roc: it names every field or ends in `..`. A tag, a list, a literal, an alternative or `as` can fail to match: `EACH PATTERN` |
| Source classes | A List model path (a field or an item field; also the value of an `{#await}` part and a slot argument) is a list each: today's lowering, `xs.get(env[d])`, O(1). Any other expression is iterated: a path whose declared type is not a `List` (`Dict`, `Set`), a range, an `Iter` chain, a call of a script function, `u.tags` where `u` is bound by a pattern |
| Iterated lowering | The items are made from the source: `List.from_iter((SRC).iter())`. The keys hole maps it (`.map(\|PAT\| KEY)`), and the item accessor takes the item at the env index, `List.from_iter((SRC).iter()).get(env[d])`, after the lines that bind the names SRC reads. The read set of the keys and of every item hole is the read set of SRC (and of the script functions it calls, 5.5): any write that reaches SRC calls them all. This is the view's lowering (DVUI, the render law): an item read costs O(n) |
| Derive (IT2) | In the op list (web, Blitz, macOS, Android) an iterated each has a derive (op 16, `n` 1 + DERIVE_NEW, no equality cut-off) in the template of the nearest element at or above it, below the nearest item: its function makes the list one time for each refresh that reaches SRC (`b` is the keys' read set), and its table holds the list. The keys, and every op whose function reads an item of the list, are its readers: a reader mark in the high half of the op's `n` (the reader, the derive's place in its template, the level: the templates with derives between the op and the derive's), and the reader's function takes the item at the env index from the list, O(1). An iterated each whose SRC reads an item of an outer derive's list has a derive that is a reader of the outer one: its list is made from the outer list. An op that reads items of two derives reads from the innermost one's list; its other reads stay O(n). No derive: a `lazy` each (op 18; it reads only the items it mounts), in a component module, in the content of a use, in an `{#await}` part, in content for a dynamic slot, past 15 derives in one template or 255 readers of one derive |
| Names of a pattern | Each is a read-only constant `boink_ei<K>.1.0`, a path from the hidden item `boink_ei<K>`: the same code in every hole, so a hole that reads `u.name` reads the item whole (the stored mark and the reports of PF3 keep working over a pattern; the compare of a map is by the whole item) |
| Writes | Only the items of a List path with a plain item name are places. In any other each, `u.age = 3`, `bind:`, `drop(u)`, `select=` and an item of an inner list of such an item are the error `EACH WRITE`, with the fix (write the container: `users = users.insert(id, ...)`). A handler may still write model fields, and a `Ctx` handler has the root's `Ctx` (its writes are root writes) |
| Index | `i` is the position in the shown sequence. An iterated each has no index path (`rows#`): a hole that reads `i` reads what SRC reads, so a write of another field does not call it. With `keep_if` (the source index in the env, 5.12) it is the error `EACH`, whose hint is the way to number the kept items: iterate them, `{#each todos.keep_if(f).iter() as t, i (t.id)}` (read-only). A pattern with `keep_if` is `EACH PATTERN` for the same reason |
| Order | `Dict` and `Set` iterate in insertion order until a `remove`, which may reorder them; rows are keyed, so they move. Sort in a function of the script for a fixed order. An infinite iterator never ends: take its first `n` |
| PF | Reports (`patch`, `keep`, `remove`, 4.5) apply to the stored eaches: a List field, also with a pattern. An iterated each reconciles by its keys |

### 5.13 A lazy list: `{#each xs as x (x.id) lazy}` (WN1 to WN7)

The template form of `Lift.each_lazy` (`Html.each_lazy`, `Mac.each_lazy`, `Dvui.each_lazy`). The host mounts only the rows in view of the scroll box, plus an overscan, and owns the window: it finds the box, measures the rows, sizes the space of the rows that are not mounted and keeps the row that has the focus. The model holds no window. The user guide is docs/GUIDE.md "Lazy lists"; the schema entry is docs/BOINK_SCHEMA.md 22.

```
<div class="h-80 overflow-y-auto" id="list">
	{#each rows as row, i (row.id) lazy={{ initial: 100 }} onrange={|r| shown = r}}
		<div class="row" onclick={|_| row.n = row.n + 1}>{i}: {row.name} {row.n}</div>
	{:else}
		<p>No rows</p>
	{/each}
</div>
```

| Part | Rule |
|---|---|
| Header | `{#each SRC as NAME[, I] (KEY)`, then zero or more options in any order, each at most once: `select={path}`, `lazy` or `lazy={{ ... }}`, `onrange={handler}` |
| Options | `lazy={{ initial, overscan, stripe }}`, whole numbers, each optional. boink writes the static text "INITIAL OVERSCAN STRIPE FLAGS" (flag 1: the items read outer fields; flag 2: a selection). The L3 type is `Lazy(s)` (`packages/core/Lazy.roc`), with the defaults 50, 4 and 2 |
| IR | `View.EachBy` kind 3 (op 18, `LAZY`): the keys hole, the header hole, and a carrier part that is no element: its tag holds the options, its kids are the range handler (a subscription of kind `range`, when there is `onrange=`) and then the item. There is no new variant, so an app with no lazy each pays no byte for it |
| Keys hole | The indexed keys (as 5.12) of the places `[start, end)` and of the pinned place, in place order. The env has three entries after those of the each: `start`, `end` and the pinned place + 1 (0: none). Without them the hole gives every place |
| Header hole | "LEN EDGES SEL": the length, the edge keys (the rows just above and below the range, ANIMATION_DESIGN 4.7) and the selected key for flag 2. It says when the pinned row is no longer at its place, and the engine then unpins it |
| Keys | The env entry of a row is its index in the source list, as 5.12. So the item accessors, item writes and `drop(x)` use the source index, and `{i}` is the index in the list, not the place among the mounted rows. A range move keeps each kept row's index, so no row moves |
| `keep_if` | `{#each xs.keep_if(f) as x (x.id) lazy}`: the places count kept items (`Lift.each_lazy_kept`). Each of the two plan holes makes one pass over the list, so a range move costs 2 passes. An index with `keep_if` stays an error |
| `select=` | Allowed: flag 2, and the header hole gives the selected key |
| Place | boink checks the place by the schema entry (`parents`, `only`, `within`): none on html; macOS the only child of a `list`; DVUI in a `scroll`, or in a `column` or `row` that is the only child of a `scroll` |
| Components and inner each | A lazy each may be in a component or in another `{#each}`. Each instance has its own state in its block |
| Handler | `onrange={\|r\| stmts}` or `\|r, ctx\| stmts`: `r : Lazy.Shown`. It keeps its write labels. Only with `lazy` (else EACH). Its write set must fit the op (LAZY HANDLER) |
| Read sets | The keys and header holes read the list, the key, the filter and the selection. A range move writes no model field, so no hole of a mounted row runs for it |
| Not stored | A lazy each has no stored mark; an edit report of a handler that names its list applies to it, and a report at a place outside the range calls no row hole (it changes the length and the space only) |
| Layout-less hosts | The test host, the native specs, a render on the server and the macOS Linux test host mount places `[0, initial)` (the static render, `View.render`). The spec step `scroll` sets the range and `expect-range` reads it. A page that the server rendered keeps its rows when it hydrates |
| `boink explain` | The rows `{#each} lazy header` (the length, edges and selection) and the keys of the each, the handler row `onrange`, and the holes of the rows |
| Language server | The hover of `lazy` gives the entry's `doc`, the options and the place rule; the hover of `onrange=` gives its type; the options of `lazy={{...}}` complete |
| Removed | `window={win}` is the error WINDOW GONE with the way to write `lazy`. Nothing of the windowed list is left in core, the engine, the hosts or the schemas |

| Target | Place | What the host does |
|---|---|---|
| html (web, Blitz) | the nearest scroll box, else the document | Mounts the range and the overscan between a top and a bottom spacer (`div`, `tr`, `li`; class `boink-spacer`) and zero-height fillers for the stripe. Measures the rows, keeps the pin and the anchor |
| macos | the only child of a `list` | The table has one row for each place; a place that is not mounted is a placeholder. The LAZY record gives the length |
| dvui | in a `scroll`, or in its only `column` or `row` | The walk draws the rows in view and sizes the leading and trailing space from the length and the mean row height |
| android | the only child of a `list` | The LazyColumn has one item for each place; a place that is not mounted is a placeholder as high as the last row laid out. The LAZY record gives the length, the host sends the range of the rows in view and the overscan, the row that holds the focus, and `scroll_to!` is `scrollToItem` |
| ios | none | The error LAZY TARGET |

Errors (boink, at the place):

| Code | When |
|---|---|
| `EACH` | `onrange=` with no `lazy`, a second `lazy`, `onrange=` or `select=` |
| `LAZY OPTION` | a field that is not `initial`, `overscan`, `stripe`, `count`, `offset` or `placeholder`, a field two times, a value of the first three that is not a whole number, a paged option that breaks its rules (docs/GUIDE.md "Paged lists"), or `on_range` (the L3 field; a template uses `onrange=`) |
| `LAZY PLACE` | the place rule of the schema entry |
| `LAZY TARGET` | the schema has no `lazy` entry |
| `LAZY HANDLER` | the write set of `onrange` does not fit the op |
| `WINDOW GONE` | `window=` |

Tests: the goldens `lazy`, `lazy_keep`, `lazy_select`, `lazy_iter`, `lazy_nested` and `lazy_table` (TestHost expects: the rows at the start and after scrolls, the pin, the item write at the list index, the render law after each step), `target_macos_lazy` and `target_dvui_lazy`, and the error goldens `err_lazy_*` and `err_window_gone`. The engine tests are in `hostlib/engine/engine_lazy_test.zig`; the host specs `lazy_basic`, `lazy_heights`, `lazy_stripe` and `examples/hydrate_lazy_l3/specs` run on the web and Blitz runners.

The apps:

| App | Content |
|---|---|
| `examples/contacts` (web) | 10,000 contacts in a 240 px box: `{#each contacts.keep_if(\|c\| matches(query, c)) as c (c.id) lazy}`. A search field writes the filter's field. A click on a row writes `sel`, an outer field that the rows read. A detail pane shows the selected contact and renames it. A button scrolls to the selected contact with `ctx.scroll_to!`. Each row has a text field (the focus pin) |
| `examples/macos/contacts` (macOS) | the same model in a `list`, with a `text-field` search, a row `onselect` selection and a detail pane |
| `examples/lazy` | 100,000 rows with an index, an item write and `{:else}` |
| `examples/table` | a `Ui.table` (a lazy body) mounted with `{@render}` |

## 6. Build

| Part | Rule |
|---|---|
| Source | `zig/boink/` (`lex.zig` P4, `parse.zig` P1 to P3, `gen.zig` P5 to P8, `main.zig` the commands and P9), a native tool built by `zig build boink` into `zig-out/bin/boink`. `zig/boink/build.zig` builds it alone (`zig build`, `zig build test`) |
| When it runs | boink builds the app: `boink build [--roc=<roc>] [roc build options] app.roc` compiles the templates of the app directory, runs `roc build` and maps the report back (5.9), in one command; `check`, `test` and `run` likewise. `scripts/roc-build-app.sh` builds an app whose directory (not `examples/` itself) has `.boink` files this way, with the same options as for roc. `zig build` makes every app step depend on `boink` and passes its path in `BOINK` |
| Pages of the build | The `.boink` files of the app directory. A page that this program does not lead to and another program of the directory does is left out (`reach.zig`), so a directory can have a program with pages for each platform. A directory with `routes/` has all of them |
| Staged copy | `<app dir>/.boink/<app>/`: the generated `Foo.roc` and `Foo.roc.map` of each `Foo.boink` (and of each file that a plugin claims, with the plugin's output `Post.boink`, 5.9), and a copy of each other `.roc` file of the app directory (not subdirectories) in which each relative path of the app header and of `import "file"` gets `../../` (the copy is two directories deeper; lines stay). An `import "file"` in the script of a template gets it too, and in a route file also the directory of that file, so a path always starts at the directory of its source. roc runs on the copy from the user's working directory, so `--output`, `--replace-dep` and the default output name mean what they mean for roc. `.boink/.gitignore` ignores the directory, so no `.gitignore` of the user changes. A lock file (`.boink/<app>.lock`) lets one boink at a time use a copy; files are written only when their bytes change, and files of deleted templates or modules are removed. The copy stays after the run, for reading the generated code |
| Command options | `--roc=<path>` (else `$ROC`, else `roc`); every other word goes to roc, the app file replaced by its copy. `run` runs `roc check` first (mapped), then `roc run` with the terminal (the app's words after the file). An app directory without `.boink` files: plain roc with the terminal |
| Local and URL packages | A package of the app header by a relative path or a URL (not the platform) whose directory holds `.boink` files is copied into the copy whose header names it, `_pkg/<key>/` (`<app dir>/.boink/<app>/_pkg/site/` for `site: "../lib/main.roc"`): its templates with the app's target, its `.roc` files with each relative header path made relative to the copy. A package named by such a package is copied the same way, inside it (at most 8 deep; a cycle is a boink error). Nothing is written outside the app's `.boink/`, so two apps that share a package build at once. roc's report on a package copy is mapped back to the package's files. A URL package is read from roc's package cache (`roc deps` when it is not there); its copy's header keeps its URL dependencies. Before roc runs: CORE MISMATCH when a package names another `core` than the app, and the warning PACKAGE BOINK when its `package.toml` has `boink = "<version>"` later than this boink |
| No files in place | boink writes nothing next to the sources: the work directory holds only the user's files, and one `.gitignore` line, `.boink/`, keeps every copy out of git (`boink new` writes it). Plain `roc check app.roc` does not see the generated modules; `boink check`, `build`, `test` and `run` take every roc option. To read a module: the copy, or `boink emit <file.boink>`; `boink emit --out=<dir> <file.boink>...` writes `Foo.roc` and `Foo.roc.map` into `<dir>` (test fixtures, tools) |
| As a Talon script | `boink build app.roc` compiles and maps in one step; its `roc` is found on `PATH` (the Talon proxy after `tln setup`) or given with `--roc` |

## 7. boink messages

Format as the Roc compiler: a title, `Foo.boink:line:col`, the line, a caret, one or two sentences.

| Code | Example |
|---|---|
| unclosed tag | `<li>` at 62:7 has no `</li>`; the `{/each}` at 75:5 closes the block around it |
| block mismatch | `{/if}` at 74:6 closes `{#each}` from 60:5 |
| name clash | `filter` is a field of `Model` and a definition in `<script>` (12:1): rename one |
| each source | `{#each todos.sort_with(...)}`: the source must be a field path, so a write can find the item, or a path with `.keep_if(f)` |
| each index | `{#each xs.keep_if(f) as x, i (k)}`: an index with `keep_if` (the env holds the source index, not the place among the kept items) |
| handler parameter | `` `onclick` needs a parameter before its statements: write `onclick={\|_\| count = count + 1}`. ``; `\|a, b\|`: the parameter of a handler is one name, or `_` |
| name clash (parameter) | `todo` is the parameter of this handler and a name of the template (Foo.boink:12:20): rename the parameter |
| statement | `onclick={\|_\| todo.done =}`: nothing after `=`. Since boink 0.16.0 any other statement is Roc's: `todo.done` alone is a Roc error at the user's text |
| write (R1) | `count = ...`: a write must be a statement of the handler, not inside an expression or a lambda |
| match branch (R1) | A `match` branch that writes has its body in braces, since a write is a statement: write `=> { memory = 1 }` |
| name clash (Roc binder, R1) | `count` is bound here by Roc (a `match` pattern, a `for` pattern, a lambda parameter or a local) and is a field of `Model` (Foo.boink:2:11): rename it |
| return (R1) | `return` in a handler: the handler ends with the model, so it has no early exit |
| copies (warning) | `todo = f(todo, model)` captures the model: this write copies the list |
| component prop | `Tally` takes the prop `unit : Str` (Tally.boink), and this use does not give it (an error); `colour` is not a prop of `Tally` (Tally.boink): the props of `Tally` are `label`, `unit` (a warning) |
| statement (edit) | `xs = xs.swap(...)`: its arguments may not read `xs`, which the statement writes in place |
| window gone | `window=` after the key of an `{#each}`: the windowed list was replaced by `lazy` (5.13) |
| lazy place | A lazy each is the only child of its parent element (white space and `{@const}` aside) on macOS: the list has one row for each place |
| event case (XS1) | `` `onClick`: an event handler is written in lower case: `onclick={\|_\| ...}`. HTML reads attribute names in any case, so `onClick` would be the `onclick` attribute, and its text would run as script. `` A name that is `on` and an ASCII letter, in any case, is never a plain attribute (not on a component or a `<boink:...>` node). The whole name is compared with its lower case, so `onkeyDown` is EVENT CASE too (CE1). For an upper-case custom element event (`onmyChange` on `<x-ce>`), the message adds: `` A custom event name with upper-case letters cannot be written in a template: listen to it with `Html.on` in a plain view. `` |
| unknown event (XS1) | `` `onfoo`: the html target sends no event `foo`. The events are the `events` list of the html schema. A name that starts with `on` and a letter, in any case, is an event handler, never a plain attribute. `` The event, lower-cased, must be in the target schema's `events` (html, dvui and macOS; html lists the HTML standard's event handlers and the Pointer, Touch, UI, CSS Animations and Transitions, Selection and Fullscreen events). A list of at most 16 events is in the message; a longer list gives "Did you mean". On html the message adds the custom element event rule (4.5, CE1): `` A custom element event goes on an element whose tag has a hyphen (`<sl-input>`), or has a hyphen in its name (`onsl-change`); its name is lower-case letters, digits and `-`. `` |
| on attribute (CE1) | `` `one` starts with `on` and a letter: a template reads such a name as an event handler, never as a plain attribute. Browsers run the text of handler attributes that are not in the `events` list (Chromium: `onwebkitanimationend`, `onsearch`), and they add new ones. Use another name (`data-one`). For a custom element event, write a handler: `onone={\|e\| ...}`. `` A name that is `on` and a letter, in any case, with a text value or no value, whose event is not in `events`. The second and the last sentence are on html only. A known event with a text value keeps its own message (`` `onclick` needs statements in braces ``, HANDLER) |
| attribute name (XS1) | `` `{v}`: an attribute name is text, not an expression in braces. boink has no spread (`{...v}`), shorthand (`{v}`) or computed name (`{n}={v}`): write the name and the value, `title={v}`. ``; `` `a"b`: an attribute name has no `"`. HTML attribute names have no white space, control characters, `"`, `'`, `<`, `>`, `/` or `=`, and boink names no `{` or `}` ... `` (also `'`, `<`, `/`, `{`, `}` and a control character, given as `U+0001`), at the first such character. The parser checks every attribute name |
| style name (XS1) | `` `style:color;background`: `color;background` is not a CSS property name. A `style:` name is one property, in letters, digits and `-` (`style:background-color={v}`), or a custom property (`style:--gap={v}`). ``; `` `style:` names no CSS property ``. A CSS property name: an ASCII letter, or `-` and a letter, then letters, digits and `-`; or `--` and one or more letters, digits, `-`, `_` and non-ASCII characters (`--café`), as the engine's style rule takes. The rule is the `names = .css_property` field of the `style:` entry in `packages/html/boink.zon`; the style value scanner of XS1 (e) sets this one property |
| Blitz: `<boink:port>` of a name other than `boink.nav` (NV1b, RT5) | `SUBSCRIPTION` | `` `name` of `<boink:port>` is `boink.nav`, not `ping`. `` A desktop app has no page that sends a port. The `blitz` target (`schema.zig` `blitz`: a copy of `html` with `platforms/blitz`, whose `port` entry of `subs` has the one word `boink.nav`). The web target takes any name. Golden `tests/boink/err_target_blitz` |
| Blitz: a literal `multiple` or a `size` over 1 on `<select>` (NV1b) | `REFUSED ATTRIBUTE` | `` `<select multiple>`: Blitz draws a `<select>` as a drop-down list of one choice, so `multiple` does nothing there. ... `` An error at the attribute's name, from `refused_attrs` of the schema (the frontend's own; `tag`, `attr`, `over`, `doc`). `over` empty: the flag or any literal value; `over` 1: a literal whole number over 1 (`size="4"`). A hole value (`multiple={b}`), `size="1"` and `<input size multiple>` pass. Golden `tests/boink/err_target_blitz` |
| `play:` on the html and Blitz targets (K1) | `REFUSED DIRECTIVE` | `` `play:pulse`: the html targets play keyframes with CSS. Use `animate-*` in `class`, or `@keyframes` in your stylesheet. `` An error at the attribute, from `refused_directives` of the schema (`docs/KEYFRAMES_DESIGN.md` 3). DVUI, macOS, Android and iOS have `play:` |
| script URL (JU1) | `` `href="javascript:go()"`: the web runtime drops a `javascript:` URL in `href`, so this attribute does nothing. Use a handler, `onclick={\|_\| ...}`. `` An error at the name of each plain attribute of an element whose literal value, after boink's entity decoding, the web hosts refuse: boink calls `refuses(name, value)` of `hostlib/urls.zig`, the rule of the hosts (a `javascript:` URL in `href`, `src`, `action`, `formaction`, `xlink:href` or `data`, in any case, with tabs and newlines inside and controls and spaces before it). A mixed value counts when its static start already is such a URL (`href="javascript:{x}"`). A hole value is the runtime's; SVG animation values (`to`, `from`, `by`, `values`) are not checked. The html target only (`script_urls` in `packages/html/boink.zon`) |
| inert hole (HE1) | `` `{name}` in `<noscript>` (Foo.boink:6:2): the browser's HTML parser reads the content of `<noscript>` as text, so the hole shows in the server render but does not hydrate. Move it out of the `<noscript>`, or write the content as static markup. `` For `<template>`: its content is not in the document, so the runtime cannot reach a hole there (it throws when the page mounts). An error at each hole in the content of `template`, `noscript`, `iframe`, `xmp`, `noembed` or `noframes`, at any depth: a text hole, an attribute with an expression, a handler, a directive, a block, `{@render}`, a component or a `<boink:...>` node. Allowed: holes in the element's own attributes (`<iframe srcdoc={page}>`), text holes in `textarea` and `title`, and `{v}` in a `style` or `script` (static text). The list is the `hole_free` field of `packages/html/boink.zon`, so DVUI and macOS have none |
| content model (MW1, warnings) | `` `<div>` in `<p>` (line 6): the browser's HTML parser ends the `<p>` before a `<div>` and makes an empty `<p>` of its end tag, so the hydration of a server-rendered page falls back to a full mount. Use a `<div>` for the outer element, or a phrasing element (`<span>`) for the inner one. `` The titles and rules are in the table below |
| ARIA (KT5, warnings) | `` `role="buton"`: `buton` is not a WAI-ARIA 1.2 role, so assistive technology ignores it. Did you mean `button`? `` The titles and rules are in the table below |
| unknown id (KT4) | `` `ctx.focus!("#usrname")`: no element has `id="usrname"` in this template, its blocks, snippets and components, so the focus would not move. Did you mean `#username`? `` (else "The ids are ..." or "No element of the template has a static `id`."). The rules are in the table below |

The rules of UNKNOWN ID (KT4, `scope.zig` `checkFocus`; boink runs it after a compile with the component prop check, and the language server gives it as a diagnostic):

| Rule | Detail |
|---|---|
| The calls | `ctx.focus!(s)`, `ctx.focus_last!(s)`, `Ctx.focus!(ctx, s)` and `Ctx.focus_last!(ctx, s)` in a handler of the template (an attribute value), where `ctx` is the handler's `Ctx` parameter (any name; `Ctx.focus!` takes any first argument), where `s` is one string literal `"#id"` and `id` has only letters, digits, `_` and `-`. Another selector (`"#${id}-list"`, `"main .row"`, a name) is not checked |
| The ids | The static `id="..."` of every element of the template: at the root, in each `{#if}` branch, `{#each}` item (an id there repeats: it counts), `{:else}`, `{#key}`, `{#await}` part and `{#snippet}` |
| An id in a component | Counts. The host looks up the selector in the whole document, and the elements of a component are in the document of the template that uses it. boink reads the template of each component the template uses (`Tag.boink` beside it), and the components that it uses |
| Not an error: an open template | When boink cannot see every id, it checks no literal of the template: an element with a dynamic id (`id={field}` or `id="row-{n}"`), in the template or in one of its components; a plain view (`{@render Mod.view at p}`); a component whose template boink cannot read or parse |
| A component template | Open: a focus call in a component may name an id of the page that uses it, and boink compiles the component without that page. (Today a component has no `Ctx` handler, COMPONENT, so the rule waits for that) |
| The hint | The nearest id (AW8's "Did you mean"), else the list of the ids, else "No element of the template has a static `id`." `scope.zig` `templateIds` gives the ids and `idHint` the hint |

The content-model warnings (MW1, `content.zig`; boink gives them after a compile, with the component prop check, and the language server as you type). A template's nesting mounts as written on the web and on Blitz, but the browser's HTML parser, which reads a server-rendered page, changes these nestings: the page then has another tree than the template, and its hydration falls back to a full mount. Each is a warning (`○`), the build goes on. The tables are the `content` field of `packages/html/boink.zon`, so DVUI and macOS have none.

| Title | Rule (parent or ancestor, child) |
|---|---|
| TABLE CONTENT | Text that is not white space, a text hole, or an element other than the table parts, `script`, `style` and `template`, directly in `table`, `tbody`, `thead`, `tfoot` or `tr` (foster parenting). On Blitz it mounts and is shown in an anonymous table cell, as on the web when the DOM API builds the table |
| TABLE PART | `tr` not in `table`, `tbody`, `thead` or `tfoot`; `td` or `th` not in `tr`; `tbody`, `thead`, `tfoot`, `caption` or `colgroup` not in `table`; `col` not in `colgroup` or `table` |
| IMPLIED END | A block (`div`, `ul`, `table`, `p`, ... the list of HTML 13.2.6.4.7) in a `p`, up to a `button`, a table cell or another scope boundary: the parser ends the `p`, and its `</p>` makes an empty `p` |
| NESTED ELEMENT | `a` in `a`, `button` in `button`, `nobr` in `nobr`, `form` in `form`, `select` in `select`; `li` in `li` and `dd` or `dt` in `dd` or `dt` with no list between; `option` or `optgroup` directly in `option`, `optgroup` in `optgroup`, `h1` to `h6` directly in `h1` to `h6` |
| FOREIGN CONTENT | An HTML element that ends SVG or MathML content (`div`, `p`, `span`, `b`, `ul`, `table`, ...) in `svg` or `math`, not in `foreignObject`, `desc`, `title`, `mi`, `mo`, `mn`, `ms`, `mtext` or `annotation-xml` |
| IGNORED ELEMENT | `html`, `head`, `body` or `frameset` anywhere in a template |
| TEXT ELEMENT | An element, a block, or a text hole with other content, in `textarea`, `title` (HTML only: an SVG `title` is an element), `xmp`, `iframe`, `noembed`, `noframes` or `noscript`; the element `plaintext` |
| LEADING NEWLINE | A `pre`, `listing` or `textarea` whose content starts with a newline (the parser drops it) |
| FOLDED NAME | An uppercase letter in the tag or an attribute name of an HTML element (not in `svg` or `math`, so `viewBox` stays; not a component, whose tag starts with a capital letter, or a `<boink:...>` node); the tag `image` (`img`); a plain attribute given twice (not `class`, which boink joins) |
| CLICKABLE LINK | (LN1) An `<a>` with a click handler (`onclick`, with or without modifiers) and no `href` and no `role`, in an HTML element tree (not in `svg`). Not a parser change: a lint. A browser gives such an `<a>` a link named from its text, and so do the web runtime and Blitz (AX3), but it is not followed with Enter on every host and it is not listed among the links of a document. Use a `<button>` for an action, or an `<a href>` for navigation |

Where the rules look: blocks (`{#if}`, `{#each}`, `{#key}`, `{#await}`) are transparent; a `{@render}` of a snippet checks the snippet's body in the place of the render; a component use checks the component's root nodes in the place of the use, and reports them at the use. The roots of a component template have an unknown parent, so a rule about the parent does not apply to them; its inner elements are checked in its own file. A plain view (`{@render Mod.view}`) is not checked.

The ARIA warnings (KT5, `aria.zig`; boink gives them after the content-model warnings, and the language server at the same point). The data is WAI-ARIA 1.2, the `aria` field of `packages/html/boink.zon`, so DVUI and macOS have none. They are warnings, so a template that compiles today still compiles: the role tables are data that can lag behind the specification, and an id can come from outside the template.

| Title | Rule |
|---|---|
| UNKNOWN ROLE | A word of a static `role` that is not a WAI-ARIA 1.2 role ("Did you mean"), or that is an abstract role (`widget`, `landmark`, ...). Each word of a fallback list (`role="switch checkbox"`) is checked. Roles of other modules (`doc-*`, `graphics-*`) and a `role` from a hole are not checked |
| ARIA ATTRIBUTE | An `aria-*` name that is not a state or property ("Did you mean"), on any element. With a static role (the first known word of `role`): a state or property that the role does not support, or one it prohibits (`aria-label` on `generic`, `presentation`, `paragraph`, ...). The global states and properties are valid on every role; `aria-dropeffect` and `aria-grabbed` are deprecated in 1.2 and take no warning; `aria-disabled`, `aria-errormessage`, `aria-haspopup` and `aria-invalid` are valid only on the roles that support them (they are no longer global in 1.2). An element with no static `role` gets only the name check: implicit roles (`<button>`) are not computed |
| ARIA ID | A word of a static `aria-activedescendant`, `aria-controls`, `aria-describedby`, `aria-details`, `aria-errormessage`, `aria-flowto`, `aria-labelledby` or `aria-owns` that no element of the template has as its `id`, with KT4's ids and hint. Not checked: a value from a hole, and every reference of an open template (as UNKNOWN ID: a dynamic id, a plain view, a component template) |

## 8. Tests

| Level | What | Gate |
|---|---|---|
| Unit (Zig) | P4 scanner (paths, binders, strings with `${}`, puns, match arms, lambda scope), expression end, record fields | `zig build boink-test` |
| Golden | `tests/boink/<case>/`: one `Foo.boink` (or a link to one) and the expected `Foo.roc` and `Foo.roc.map`, or `messages.txt` for a template boink must reject, or `report.txt`, the report of `boink check app.roc` in a copy of the case (5.9). A case may hold several `.boink` files; each has its golden. Cases: `todomvc` (links `examples/todomvc/TodoMvc.boink`), `features` (`{:else if}`, `{#key}`, `{@const}`, `style:`, mixed attribute text, `{#each}{:else}`, a nested `{#each}`, sequences and `if` in handlers, entities, white space), `m2` (`Shop.boink` and the component `Counter.boink`: snippets with path and value arguments, a component at the root and in an item, `{#key as}`, an index, a `Ctx` handler, `{@render Plain.view at plain}`), `m3` (`Clock.boink`: every kind of subscription, task nodes with a name and with a key, a `Ctx` handler and a port in an item), `m4` (`Board.boink`: an `{#each}` over a derived index list, with item writes, `drop`, a filter field write and `{:else}`), `edits` (`Edits.boink`: each edit statement of 4.5 with its report, one under an `if`, the stored mark on the root each and none on a derived list, and the handlers that get no report: a list written also by `drop_if`, by `model =`, a `keydown` that was `\|quiet` until 0.14.0, in an item, and a `swap` of a list no each shows), `err_*` (`\|quiet`, unclosed tag, block mismatch, name clash, each source, statement, reserved name, an outer field in a `select=` item, a recursive snippet, a `Ctx` handler in a component, a subscription without its argument, an index with `keep_if`, a key that reads the index (`err_each_index_key`: `(i)`, `(i.to_str())`, `(h.n + i)`, and `(h.i)`, which compiles), a component use with a missing and an unknown prop, a focus call's unknown literal id: `err_focus_id` (the hint), `err_focus_none` (`Ctx.focus!(ctx, s)`, no static id), `err_focus_component` (`ctx.focus_last!`, the ids of a component in the list)), `err_hole_template`, `err_hole_noscript`, `err_hole_iframe`, `err_hole_xmp`, `err_hole_noembed`, `err_hole_noframes` (HE1: a hole of each kind in an element whose content takes none), `warn_table_content`, `warn_table_part`, `warn_implied_end`, `warn_nested`, `warn_foreign`, `warn_ignored`, `warn_text_element`, `warn_leading_newline`, `warn_folded` (MW1: the warnings of each rule; a case with warnings only compiles, exit 0), `content_ok` (MW1: valid tables, lists, SVG and MathML through blocks, a snippet of cells, a component of rows, `viewBox`: an empty `messages.txt`, so no warning), `warn_aria_role`, `warn_aria_attr`, `warn_aria_id` (KT5: each rule, and the forms it does not check), `aria_ok` (KT5: globals, fallback roles, references to ids of the template, holes: an empty `messages.txt`, so no warning), `aria_open` (KT5: a dynamic id makes the template open, so its references are not checked: an empty `messages.txt`), `err_script_url` (JU1: `javascript:`, `JavaScript:`, ` javascript:`, `java&#x9;script:`, `javascript:{id}`; a URL hole and a `title` are not errors), `hole_rcdata` (HE1: text holes in `title` and `textarea`, `srcdoc={v}`, `{v}` in a `style` in a `template`), `focus_ids` (KT4: a literal id at the root, in a branch, an item, an await part, a snippet and a component; selectors that are not checked), `focus_dynamic`, `focus_dynamic_comp` and `focus_view` (KT4: an open template, its unknown literal is not an error), `check_map` (`report.txt`: a hole error in `Jobs.boink`, the field update boink wrote for a `bind:checked`, an error in `app.roc`, which also reads `note.txt` through `import "note.txt"`), `read_sets` (5.5, RS1 and RS2: `Sets.boink`, linked from `tests/spec/read_sets_tpl`, and `More.boink`; their explain goldens show which item-function holes narrow), `derived`, `derived_comp` (5.5, DS1: what a call of a `<script>` function reads, in a template and in a component), `derived_attacks` (one template for each form that boink must not narrow; no `app.roc`, some forms warn or fail in Roc), `err_derived_item`, `err_derived_await`, `err_derived_tpl_callee`, `each_reads` (EL1, 5.5: the places an item reads or writes outside its item and the watch of each each, a key that reads its own list, `\|full` in an item; IL1: a derived list keyed by the title keeps the item label), `err_select_list` (an item of an `{#each ... select=}` reads its own list) | `zig build boink-test` (`scripts/boink-test.sh`) |
| Compile | `roc check` of each golden case with an `app.roc` (`features`, `m2`, `m3`, `m4`), and `boink check` of each `examples/<app>/` with `.boink` files | `zig build boink-test` |
| Test host | `roc test` of a case `app.roc` with expects: `m2` fires events on `core.TestHost` (component writes at the root and in an item, snippet aliases, `{#key as}`, index, the plain view), `m3` fires subscriptions (timer, window, URL, a port in an item) and counts the task nodes; both check the model, the HTML and the render law. A `Ctx` handler cannot run in an `expect` (it is effectful): the browser tests cover those | `zig build boink-test` |
| Browser | TodoMVC template against the TodoMVC suite; jsbench and stress templates against `tests/e2e/jsbench_l3_test.roc` and `stress_l3_test.roc`; `examples/outer` against `outer_test.roc`; later copies | `zig build e2e-templates-1` and `e2e-templates-2` (the two parts of `zig build e2e-templates`, 3.1) |
| Promises | The check host is the oracle for inferred modes and read sets: any broken promise line fails a browser test (`TodoPage.close!`) | as now |
| Copies | `examples/copies_l3/app.roc` as `.boink` with `tests/e2e/copies_test.roc` | `stat_write` below 4 KB, as now |
| Size | TodoMVC, jsbench, copies: generated against hand-written L3 | never larger than L3; TodoMVC within 0.5 KB of the golden. Status: TodoMVC 120,915 against 142,028 (pass); jsbench 81,635 against 80,389 (miss, 3) |
| Allocations (done 2026-11-22, 12.3) | The check host counts Roc allocation calls and requested bytes for each update (`stat_allocs`, `stat_alloc_bytes`). Each browser scenario with a hole count gate (TodoMVC add and toggle, jsbench select, swap and append, the outer note, stress add and "+") also has a committed limit for both numbers in `tests/e2e/alloc_limits.txt` | A count over its limit fails; time is reported and does not fail. A limit changes only in a commit that says why |

## 9. Milestones

| Step | Work | Gate |
|---|---|---|
| M0 (done) | Hand-written golden (then `experiments/boink-golden/`, now `tests/boink/todomvc/` and `examples/todomvc/`), sizes, browser run (3) | 14 of 15 pass; the 15th is a hole count of the template (3.1) |
| M1 (done) | boink version 1: P1 to P9; elements, text, attributes, `class:`, `style:`, `bind:`, handlers with mode inference, `{#if}`, `{#each}` with outer fields, `{#key}`, `{@const}` | emits the golden (section 11 lists the changes from the hand-written one); TodoMVC `.boink`: 15 of 15 browser tests pass (`zig build e2e-templates`), 120,915 bytes |
| M2 (done) | Components on a structural scope record, snippets, `{@render}` of L3 views, `{#each ..., i}`, `{#each ... select=}`, `{#key as}`, `Ctx` handlers at the root | jsbench as `.boink` (`examples/jsbench`): `jsbench_l3_test` passes with the hole counts of L3 (3.1); 81,635 bytes against 80,389 for L3 (3) |
| M3 (done) | `Ctx` handlers in items (the handler at the root type, its `Ctx` zoomed to the item, no `lift_act_with`), subscriptions (`<boink:port>`, `every`, `window`, `url`) and task nodes (`<boink:task>`, with a key) | stress as `.boink` (`examples/stress`): `stress_l3_test` passes (3.1); 142,763 bytes against 178,817 for L3 (3) |
| M4 | Svelte 5 direction: the op list emitted in place of `Template.lower` (done, release-ops flavor, 5.10); read and write sets to the host (done, 5.11: the `ops` and `release-ops` flavors, a hole skips a write with no common field, hole calls -25% TodoMVC, -30% stress); derived values: an `{#each}` over a derived index list, its indexes kept by the host (done, 5.12); scalar derived values are script functions (5.12) | hole counts fall for root writes; size table (5.10: TodoMVC 106,287, jsbench 77,251, stress 139,735 with release-ops) |
| M5 (D1 done) | Dev mode, 12.1: `boink dev app.roc` on the web host, then desktop and dvui. Level 1 (reload with a new build) for any app, also L3 only; level 2 (markup without a build) for templates; level 3 (model kept over a build) after its probe | 12.1 gates |
| M6 (planned) | Language server and grammar, 12.2 | 12.2 gates |

## 10. Open questions

| Question | Plan |
|---|---|
| Q1: an item writes an outer field; does a block outside the list that reads it (another `{#if}` branch) refresh? The `each_shared` rule refreshes the item, its ancestors and the list | M1 test app; if not, a mode bit "origin: root" (glue change) |
| Q2: the fingerprint of a large outer field (a list) costs its `Str.inspect` at each refresh | Since M4 (read sets) only at a refresh after a write to an outer field; since C2 no fingerprint at all: a write of the outer field refreshes all items (`examples/outer`, `tests/e2e/outer_test.roc`, 8.1 E7) |
| Q3: generated files next to the source and a managed `.gitignore` block, or a separate folder | decided in M1: next to the source, with the managed block (Roc imports resolve in the app folder). Changed after M4: boink builds the app from a staged copy (`.boink/<app>/`, section 6), so a build needs no generated file next to the source; GM1 (0.0.3) removed `boink gen`: nothing is written next to the source, and `.boink/` is the one `.gitignore` line |
| Q4: model type in another module (`import Types exposing [Model]`) | boink reads that file's alias with the same P3 scan |
| Q5: multi-line expressions in attributes | copied line by line; map per line |
| Q6: golden 1.7 KB over the probe | measure the `EachBy` fingerprint against `Switch`, and `boink_str` instances |
| Q7: editor support | Planned (section 12.2, milestone M6): a language server `boink lsp` and a tree-sitter grammar. Until then `boink check` and `boink build` map errors (5.9) |
| Desktop (`Dvui`) | The IR is shared, but element names and props differ. Not in M1 |
| Q8: what stays coarse after M4 | Listed in `docs/BOINK_SIGNALS.md` 8.1. For boink: read sets are lost at function calls and `model` (E1; boink now reads what a function of the `<script>` reads, 5.5); a derived value is computed again by each hole that calls its script function (E4, no cache, 5.12); the `EachBy` fingerprint stayed (E7; gone in C2); `{#key e}` compiled one template for each key value and the host never freed it (E8, fixed after M4: `Switch(1, ...)`, one template, and the host frees unused switch branches) |

## 11. Changes from design pass 1 (M1)

Found while implementing; the golden in `tests/boink/todomvc/` has them.

| Item | Pass 1 | Now | Why |
|---|---|---|---|
| Header line 2 | a note on the hand-written golden | `## boink 0.1.0, source hash <hex>` | Tells which source and which boink made the file |
| `import` lines in `<script>` | copied with the script | moved to the import block, without duplicates; the copy starts after them | Roc wants imports before definitions; `core.Ctx` was imported twice |
| Item accessor calls | `boink_item_0(m, env, d + 0)` | `boink_item_0(m, env, d)`; the accessor adds its depth | `d + 0` said nothing; the accessor knows its depth |
| Accessor numbers | by depth | by `{#each}` in document order; the depth is in the section comment | Two sibling eaches at depth 0 need two accessors |
| Helper parameters | `\|a\|`, `\|b\|`, `\|parts\|`, `\|p\|` | `\|boink_v\|`, `\|boink_b\|`, `\|boink_parts\|`, `\|boink_p\|` | A lambda parameter that shadows a top-level name of the module is a Roc warning, and app builds fail on warnings. The other generated parameters start with `boink_` too (GN1: `boink_m`, `boink_env`, `boink_d`, `boink_ev`, `boink_sc`, `boink_props`) |
| Handler comments | free text (`quiet: draft is no each source`) | `<loc> <event>, <no list\|shape\|full\|item\|list>` (`quiet` until boink 0.13.0), or `<event>\|<mode>` when the template gives the mode; `bind:value (input)` for a binding | Systematic |
| Fingerprint comment | `outer reads` | `outer fields` | Writes count too (5.6) |
| Location of `{#if c}` | 68:12 (a typo in the golden) | 68:13, the start of `c` | Every hole comment points at its expression |
| White space | a text of only white space between two tags goes | JSX rule (4.2) | Keeps `<b>a</b> <i>b</i>` and still drops layout |
| Sequence and condition names | `m1`, `c` | `boink_m1`, `c` then `boink_c1` | `boink_` names cannot clash with user names |
| `{#each}` without a key | open | error in version 1 | A write must find its item by index, the host keys items by the key hole |
| A body of several nodes | open | `{#if}` with one arm: one `Show` for each node, sharing the flag hole; `{#each}`, `{#key}`, `{:else}` branches of a `Switch`: error (one root) | The core IR has no fragment |
| Mixed attribute text `a="x {e}"` | "the parts joined" | `Str.join_with(["x ", boink_str(e)], "")` | No nested string literals in an interpolation |
| Freshness | hash check | compare the output with the file | Simpler, and exact |
| `if` in generated code | `if c x else y`, `if b "1" else ""` | `if (c) x else y`, `if (boink_b) "1" else ""` | `roc fmt` adds the parentheses; the output must be stable under it |

### 11.1 Changes in M2

| Item | Before | Now | Why |
|---|---|---|---|
| Components | `Scope(s, a)` of the layers doc (4.3) | a record `{ get, over, step, modes }` made at the use site, and props as functions of `(boink_m, boink_env, boink_d)` | No new core type: the record is structural, and the use site knows the path, the depth and the modes |
| Snippets | `Scope(s, a)` | expanded in place | Each use gets its own holes and analysis (outer fields, write modes); no new runtime value |
| `{#key e as k}` | its own match function with `k` | a prelude line `k = e` | Holes under the block already read the model; the block remounts when `e` changes |
| Reserved names | `model event ctx m env d ev i c f mode` | `model event ctx m env d ev` (and `scope props` in components) | The generated code now names its other parameters `boink_i`, `boink_f`, `boink_event`, `boink_mode`, so `i` and `f` are free for templates (an index is often `i`) |
| Statements | `path = e`, `drop`, `model = e`, `if` | also `select` and effect calls | `each_sel` and `Ctx` handlers |
| Header | `boink 0.1.0` | `boink 0.2.0` | Output changed |

### 11.2 Changes in M3

| Item | Before | Now | Why |
|---|---|---|---|
| `Ctx` in an item | a reply at the root type with the env | the handler at the root type, and `ctx = Ctx.zoom(boink_ctx, boink_zoom_K, d)`: `boink_zoom_K` is a `Ctx.Zoom` made from the item accessors with `step` 0 | The user writes item replies (`\|r\| { ..r, n: r.n + 100 }`); `Ctx.zoom` lifts them with the env the host gives at reply time, so a moved item gets its reply. No `take!`/`put` around the handler |
| The `Ctx` parameter | `ctx` | `boink_ctx`, and a prelude line `ctx = boink_ctx` at the root | In an item `ctx` is bound to the zoomed `Ctx`, which cannot shadow a parameter of the same name |
| An effect statement | its prelude lines in the arm | its lines in a block of their own | Two effect statements may bind the same names (`ctx`, an item) |
| `focus_keyed` | (L3) | no template form: a write of a field outside the lists misses every keys hole by its sets (`<button onclick={\|_\| a = a + 1}>` in `Stress.boink`; it was quiet until boink 0.14.0) | `Keyed` is gone; such a write does not visit the items either |
| `on=` | an attribute name `on<event>` | also `on` alone, the handler of a subscription | The event comes from the subscription |

## 12. Dev mode, language server, allocation gate (design, 2026-11-22)

Built so far: D1 and D2 (12.1, 2026-11-24) and the parts of 12.2 and 12.3 their sections mark done. The order of this work among the other next items is the work queue at the top of `docs/BOINK_WRITES.md` (items 2, 4 and 5). The source is a comparison with roux and its rocstache templates (https://github.com/Eldhus/roux at `e147f21`, https://github.com/Eldhus/rocstache at `ec1d555`) and with Terrocotta (https://github.com/obust/terrocotta at `d497a06`), read and not run. Evidence labels as in the signals doc.

What roux has that this project lacks [source: its `docs/templates.md`]: an edit to markup reaches the browser without a build and the app keeps its state (templates are bytecode beside the executable, not Roc code); a language server and a tree-sitter grammar. What Terrocotta has [source: its `bench/README.md`]: a committed limit of allocation calls and bytes for each benchmark, which fails a run, while time does not.

### 12.1 Dev mode

One command, `boink dev app.roc` (all `boink build` options). It builds, runs the app on a dev host, watches the app directory, and sends each change to the running app. It works for an app with no `.boink` file too: boink already runs plain roc for such a directory (section 6).

Three levels. Each edit takes the lowest level that is correct for it.

| Level | Edit | What happens | Layers | State of the app |
|---|---|---|---|---|
| 1. Reload | Any `.roc` file; a hole, handler, script block or model type of a `.boink` | A build. Then the web page loads the new wasm; the desktop and dvui hosts start the new program in the same window place | L3 and templates | Lost, unless level 3 |
| 2. Markup | A `.boink` edit that leaves the generated Roc code the same: static text, elements, static attributes and classes, order and nesting of blocks, a hole moved or used one more time | No build. boink writes the new specs to a side file; the engine compiles the templates again and mounts the view with the model it holds | Templates only | Kept: the model is not touched. Focus, scroll and text selection are lost (a new mount); fix later by adopting nodes, as hydration does |
| 3. Model kept over a build | As level 1 | The dev host saves the model before the reload and gives it to the new program | L3 and templates | Kept when the model type is the same; else a normal start and one line that says so |

Why L3 has no level 2: an L3 view is Roc code, so each edit of it is a build. This is the same split as roux has ("an edit to a hole's Roc ... Roc builds the app again and it restarts"). L3 gets levels 1 and 3. A message on an error is shown over the page or the window and in the terminal, and the last good build keeps running (as roux dev).

**Level 2, how.** It fits the op list of 5.10, because a spec is plain data and names its functions by number:

| Part | Change |
|---|---|
| Split of the generated module | boink can already tell the two parts apart: the specs (`boink_spec_K`: op codes, `n`, `a`, `b`, the hole numbers, and the label table of `docs/BOINK_WRITES.md` W1) and the code (holes, keys, handlers, branch tables). An edit is level 2 when the code part is the same and each number a new spec uses exists. D2 checked the numbers: boink numbers holes and handlers by place, so a moved hole gets a new number. boink keeps this (a new numbering changes every golden); `boink dev` maps each new number to the old one with the same arm body. D2 result below |
| The side file | Web (D2): no file. The specs go as a message on the dev server's event stream, as D1's messages. Desktop and dvui (D3) can write the same bytes to `.boink/<app>/specs.<n>` |
| A dev flavor of the platform | As `release-ops`, plus: the engine keeps the boxed functions of the first op list by kind and number, and builds the ops of a new spec from them. A switch branch carries its spec number, so the engine can use the new list of a branch without a call. No app code changes |
| The engine | In `hostlib/engine` behind a comptime option `dev`, so the web, desktop and dvui hosts share it. Off in a release build: no byte in a release host |
| The trigger | Web: the dev server tells the page over a socket. Desktop and dvui: the host polls the stamp of the side file (the file stamps of desktop M7) |
| Text in a hole | `{"Total: ${n}"}` is Roc, so an edit of it is level 1. Text outside holes is level 2 |
| Static directives (`animate:`, `transition:`, `in:`, `out:`, docs/BOINK_SCHEMA.md 12, 14 and 19) | The op list has `boink_static_spec(Anim.intro(Anim.fade({ duration: 200 })))`: Roc computes the op when the view is built. The engine checks the base spec, so `boink dev` computes the op from the fold template of the kind (`fold` in `packages/html/boink.zon`, the texts of the engine `html.Anim`; `markup.zig` `foldStatic`), when the options are literals. Then an edit of the markup or of the directive's value (a kind, an option, a modifier) is level 2. A value boink cannot compute (a user name: a `<script>` function, an import or a qualified name; `Anim.custom`; a computed option) makes each edit of that template level 1, with the reason in the terminal. A unit test checks each fold template against the expects of `packages/html/Anim.roc` |

**Level 3, open.** The model must pass from the old program to the new one. The two have separate memories (two wasm instances; two processes), and the layout may differ. Ways, to probe in this order:

1. A copy by layout: the host copies the model as bytes plus its heap parts when both builds report the same layout identity (roux checks such an identity from `roc glue` for its templates). No user code. It ties the dev host to the compiler's layout; a release host is not affected.
2. Functions from the app: `save : Model -> Str` and `load : Str -> Try(Model, _)` in the app record, used only by the dev host. Exact, and good for an app that already persists its model.
3. Replay: the dev host records the events and runs them again on the new build. No model access, but it breaks when the edit changes what an event meant.

Not decided. Closures in the model (a view or a handler held as data) rule out 1 and 2 for that field.

| Step | Gate |
|---|---|
| D1 (done 2026-11-24): `boink dev` on the web host with level 1; errors over the page; the last good build stays | An edit of `examples/todomvc_l3/app.roc` (L3) and of a hole in `TodoMvc.boink` each reach the page; a build error does not stop the page. Pass: `scripts/dev-web.sh` (CI step `dev-web`), D1 result below |
| D2 (done 2026-11-24): level 2 on the web host | An edit of a class and of a static text in `TodoMvc.boink` reaches the page with no roc run, and the todos typed before are there. Target: under 100 ms from save to paint. A release wasm is byte-identical to one built before D2. Pass: median 48 ms; D2 result below |
| D3: levels 1 and 2 on desktop and dvui | The same two edits in a desktop template app; the window keeps its place |
| D3a (done 2026-11-24): the engine frees what a swap keeps and gives the root | A test swaps twice (the first when the root's generation wraps), finds the root only through the engine, then unmounts and frees with the leak-checking allocator: no leak. Release wasm byte-identical. D3a result below |
| D4: probe for level 3, then build one way | The L3 TodoMVC keeps its todos over an edit of its view |

**D1 result (2026-11-24).** What was built:

| Part | File | What it does |
|---|---|---|
| The loop | `zig/boink/src/dev.zig` (`boink dev`) | Starts the dev server, then builds with `boink build` (default `--opt=dev`, the wasm options of `scripts/roc-build-app.sh`) into `<app dir>/.boink/<app>/web/app.wasm`. It polls the stamps (name, size, time) of the app directory's files every 100 ms (`--poll-ms`), not subdirectories and no inotify: this machine had 6 of 128 inotify instances free. A change waits until the files stay the same for one poll, then builds. A file that is saved while a build runs starts one more build after it: code (`.roc`, `.css`, `.js`), a template, a file of a plugin or of `assets/`, and any file whose name is in quotes in a source. Other files do not, because a build can write a log there (`stampOf`). Test `tests/boink/dev_saved`. roc's summary line decides a good build (roc exits 0 with errors) |
| The transport | a call in boink, then SSE | boink posts one message per event to the server (0.0.9: `devserve.Server.post`, in the boink process; 0.0.8 wrote one JSON line to the stdin of the Node server): `reload` (build N) or `fail` (the report). The server sends each one to the pages on the event stream `/__boink/events`. A page that connects gets `hello` (the current build and error), so a page of an old build loads again. D2 (specs) and D4d (the kept model) add message types on the same path. When boink ends, the server ends with it |
| The server | `zig/boink/src/devserve.zig` (0.0.9; in 0.0.8 `platforms/web/www/dev.mjs`, a Node program) | Serves one app under its `Web.base`: the shell and the boot that `boink build` writes (unhashed, `boink site --dev`) with `<script src="/__boink/dev.js?build=N">` added, `_boink/runtime.js`, the dev `_boink/app.wasm`, the other `www/` files (subdirectories too), the shell for a path with no file extension (history fallback). A change in `www/` loads the page again with no build. It has no routes of the effect examples (`/quote`, sockets): use `serve.mjs` for those. With the app's own server (`Options.upstream`, web-tooling 3.1.3), it sends the other paths to that server: see the next table |
| The page side | `platforms/web/www/dev-client.js` | `reload`: loads the page again (state lost, level 1). `fail`: shows the report in a panel at the bottom (`#boink-dev-overlay`, a child of `<html>` after `<body>`, so not in the app's DOM); the page keeps running. The next good build removes it |
| The terminal | boink's stderr | `build N ok in T ms`, or the mapped report (5.9) and `build N failed ...; the page keeps the last good build`. A crash of a web app is `the app crashed: <message>`, once for each message of a page load: `dev-client.js` posts it on `/__boink/keep`. A desktop app that ends by itself is `build N ended (signal\|exit C)`, not on Windows |
| `--stdio` | `dev.zig` `followStdin` | For a program that starts `boink dev`, such as an editor. The messages and the output of a desktop app go to standard output. A thread waits for the end of standard input and then sends SIGTERM to the process group of boink, so a build that runs ends too. When boink does not lead its group, and on Windows, a build that runs first goes to its end. A pipe also closes when the other program crashes. Test `tests/boink/dev_stdio` |

The proxy to the app server (`devserve.zig` `proxy`; 0010 web-tooling 3.1.3, step WT-D1):

| Part | Rule |
|---|---|
| Which paths | `.all`: every path but `/__boink/*` and `<base>/_boink/*`. `.paths`: only a prefix and the paths below it (`/api` is `/api` and `/api/x`, not `/apix`). The Host check comes first |
| Request | Method, target, headers and body as they come; `Host` stays. boink writes `x-forwarded-for: 127.0.0.1`, `x-forwarded-host`, `x-forwarded-proto: http` and `connection: close` (one request for each connection to the server) |
| Answer | Streamed as it comes, with `cache-control: no-store`. The page's connection ends after it |
| HTML | `text/html` with no `content-encoding`, at most 16 MiB: the dev client (`dev.js?build=N&ssr=1`) before `</head>`, else after the `<body>` tag, else at the end; a new `content-length`. Compressed HTML passes as it is, and boink prints once: `server: compressed HTML has no dev client; do not compress when BOINK_DEV is set` |
| WebSocket | A request with `Upgrade` and the server's `101`: bytes both ways until one side ends. It is one connection of the 64 |
| Server not ready | `Server.setUpstream(null)` while the server stops or starts, `setUpstream(port)` when it listens (event `server` to the pages). A request waits for a port and a connection for at most `hold_ms` (20 s), then gets 502 with the dev client (`down=N`). That page loads again when the event `server` (or `hello`) has a number above N |

| Measure (this machine) | L3 TodoMVC | Template TodoMVC |
|---|---|---|
| `boink build`, `--opt=dev` | 0.55 to 0.69 s | 0.13 to 0.22 s |
| The same with `--opt=speed` (for comparison) | 2.2 s | 1.5 s |
| Save to paint of the new page (100 ms poll, one settle poll, build, reload) | 780 to 850 ms | 290 to 370 ms |
| Save to overlay (syntax error) | 130 to 210 ms | 320 ms |

Release: the dev code is in new files only (`devserve.zig` from 0.0.9, `dev.mjs` in 0.0.8, `dev-client.js`, `dev.zig`). `runtime.js` and the host do not change, and `scripts/release.sh` puts `dev-client.js` and `index.html` into the check bundles only. A release wasm built with the new boink is byte-identical to one built with the boink before D1 (TodoMVC L3 and template, the D1 commit message has the hashes). A template app builds on the check platform (`main.roc`, the view lowered), not on the `ops` flavor of `scripts/roc-build-app.sh`; pass `--replace-dep` for another platform. The desktop loop (`tests/blitz/dev/run.sh`, `host/src/dev.rs`) does not use `boink dev` and does not change.

**D2 result (2026-11-24).** Level 2 on the web host. Decisions of the probe:

| Question | Finding | Decision |
|---|---|---|
| Hole numbers under a moved hole | boink numbers holes and handlers by place. Two filter links of `TodoMvc.boink` that swap places swap the arms 10 and 11 of `boink_texts` and `boink_acts`. A line added above the holes changes only comments and the source places in `crash` strings | boink keeps its numbers (the goldens stay). `boink dev` compares the code with comments and source places removed, and maps each new arm number to the old number with the same arm body (`zig/boink/src/markup.zig`) |
| When an edit is level 2 | | Only `.boink` files changed; the code of each module is the same as in the running build (as above); only the root module (`ops = Foo.ops` in `app.roc`) has new specs, and only its `boink_spec_0`; no component and no plain view in it; each number of the new spec (after the map) has its function in the root list of the running build. Else level 1, with the reason in the terminal |
| Side file or message | The SSE path of D1 already goes to the page, and the server keeps the state for a page that connects later | A message: `{"type":"specs","build","seq","data"}`. No file, no fetch. D3 can write the same bytes to a side file |
| The dev flavor | D1 builds a template app on the check platform, with the view lowered: there is no op list to swap | A template app on `platforms/web/main.roc` builds on `dev.roc` (made by `zig build`): the check platform with the app's `ops` and the dev host. An L3 app and an app on another platform stay at level 1, as in D1 |
| The engine part | | `hostlib/engine/engine.zig` `devSwap` (only with `H.dev`): reads the specs, takes the boxed functions by kind and number from a root op list of the running build, frees the old blocks, branches and templates, compiles the new ops and mounts the root with the model it holds |
| The page side | | `dev_specs`, a dev-only export of `platforms/web/host/dev_host.zig` (the root of the dev host only). It calls the view again for a fresh root op list (the same functions), then `devSwap`. `runtime.js` gets `devApply` (call, then apply the ops), and stops the render law check after a swap, as the static render is the build's |

| Measure (this machine, headless Chromium, 25 ms poll) | Value |
|---|---|
| Save to paint, level 2: 5 text edits, 1 class edit | 42 to 56 ms, median 48 ms |
| Save to paint, a moved hole | 40 ms |
| boink's part (emit, compare, send) | 2 ms |
| Save to paint, level 1 of the template (for comparison) | 209 to 240 ms |

The poll of `boink dev` is now 25 ms (it was 100 ms): one stat of each file of one directory. A level-2 edit waits for about two polls.

Release: the hosts of the other flavors are byte-identical to those of HEAD (sha256 of all five), and so are the release wasms (TodoMVC L3 and template, `--opt=speed release`, the hashes of D1). The dev code is in new files (`dev_host.zig`, `markup.zig`) or behind `H.dev` in the engine. A first try that tested a `comptime false` flag in `host.zig` and in `addTemplates` changed the release objects (the numbers of anonymous symbols, then the order in the linked wasm), so the dev host has its own root file and `addTemplates` does not change. `runtime.js` changes (`devApply`; the law check after a swap); the release copies it.

Test: `scripts/dev-web.sh` (CI step `dev-web`, now after `zig build host boink`), 37 checks: a text edit 5 times, a class edit and a moved hole reach the page with no build (the terminal's build count stays), the todos stay, the moved links keep their own holes and handlers, a new page gets the markup in `hello`, a hole edit is still level 1, and the fix of a broken hole is level 2 (its code is the running build's). Mutants: no level-2 path in boink fails 5 checks; a model lost at the swap fails 6; the number map off fails 3.

Limits: focus, scroll and text selection are lost at a swap (a new mount). A switch branch, a component and a plain view are level 1. A keyed reply sent to the root before a swap goes nowhere (the root has a new handle).

**D3a result (2026-11-24).** The engine frees what a swap keeps and gives the root block, so a host does not track the allocations of `devSwap` and does not find the root itself (`docs/gpu/blitz-design.md`, D3a row). In `hostlib/engine/engine.zig`:

| API | Hosts | What it does |
|---|---|---|
| `rootBlock() ?u32` | all | The live root block, or null. The root is block 0: the first block a host mounts, and the root that each `devSwap` mounts |
| `removeRoot()` | all | A host's unmount: removes the live root block, its children and their nodes. Nothing when no root is live |
| `devDeinit()` | `H.dev` only | At exit, after `removeRoot`: `freeAllTemplates`, then the op list of the last swap and its strings (`H.dropStr`), then the root op list that the ops borrow functions from (`H.dropLowered`). It is safe with no swap |

Why the root stays block 0: `refreshAll` and the debug check (`verify`) start at block 0. A swap frees the old root last, so the new root takes index 0 again. But the engine does not use a block again when its generation wraps, so after 4096 swaps the new root was another block, the refresh read a freed block, and an unmount of block 0 left the root. Now `devSwap` frees index 0 for the new root also when its generation wraps (a handle of its first generation is 4096 swaps old), and it fails when the new root is not block 0. A first try kept the root index in a variable that `refreshAll` read with `H.dev` only. It changed the release host objects (the numbers of the anonymous symbols, as in D2), so `refreshAll` and `verify` stay as they were.

| Check | Result |
|---|---|
| Test `hostlib/engine/engine_dev_test.zig` (in `zig build test`): a fake host, two swaps (the first when the root's generation wraps), a swap that does not fit, two refreshes, `removeRoot`, `devDeinit`, under the leak-checking allocator. It finds the root only through `rootBlock` | Pass |
| Mutant: `devDeinit` frees only the templates | Fails: 7 leaks (the swap's strings and op lists) |
| Mutant: `devSwap` as before D3a (index 0 not freed again, no check) | Fails: no root after the swap |
| Mutant: index 0 not freed again, with the check | Fails: the check stops the swap |
| Web dev host (`dev_host.zig`, `runtime.js` `devApply`) | It has no unmount and no deinit (the page ends with the wasm instance), so the exit problems do not occur there. The refresh after 4096 swaps is fixed in the engine. No change to `dev_host.zig` or `runtime.js` |
| Release | The release host objects (release, gates-release, nosets-release) and the release wasms (`--opt=size`, flavor `release`) of TodoMVC, the TodoMVC template, jsbench and `subs.roc` (`every`) are byte-identical to those built before D3a (`cmp`) |

The desktop adapter (`platforms/blitz/engine/engine.zig`) can then drop its work-arounds: `DEV_OPEN`, `DEV_HEAP`, `DEV_STRS`, `devTrack`, `devMoved`, `devStrGone`, `devRemoveRoot` and its own `devDeinit`. Its unmount and deinit call `E.removeRoot()`, and its deinit calls `E.devDeinit()` (when `DEV`) after `E.freeAllTemplates()` and before it decrefs `LOWERED` (the desktop's `dropLowered` takes the view out of `LOWERED`).

**D4b result (2026-11-24).** `boink dev` puts `keep` in its copy of the app (`docs/DEV-MODEL-KEEP.md` 7.1, boink row). Each build of `boink dev` is `boink build --dev-keep`:

| App | The copy (`<app dir>/.boink/<app>/`) | Platform flavor |
|---|---|---|
| Any app, L3 too | Staged as a template app is (before D4b an app with no `.boink` file was built in place) | |
| No `keep`, has `Model` | `keep` added to the header's list; at the end a comment and two lines: `keep : Ctx.Keep(Model)` (the record type written out when the app does not import `Ctx`) and `keep = { save: \|m\| Json.to_str_try(m)..., load: \|text, _fresh\| Json.parse(text)... }` | `keep.roc`, `gates-keep.roc`, or `dev-keep.roc` for a template app (made by `zig build`) |
| The added lines do not check, and the app has no other error | The lines are removed and roc runs again. One line names the type that roc names (`Random.Seed` for jsbench) and the fixes: `encoder_for : _` in the type, `to_str_try`, or a `keep` of the app | The plain flavor |
| The added lines and the app both have errors, or roc crashes | The lines are removed and roc runs again, so the report is the app's (roc nightly-2026-11-15 crashes in `monotype` on a template with a type error in a hole when the lines are there) | The plain flavor |
| Exposes `keep` | The app, unchanged | The keep flavor |
| Defines `keep` and does not expose it, or has no `Model` | The app, unchanged | The plain flavor |

| Part | File |
|---|---|
| Source edits (expose, add, the type text hash, where roc's errors are) | `zig/boink/src/keep.zig` |
| `--dev-keep`: the plan, the copy, the flavor, the second roc run | `zig/boink/src/main.zig` (`keepPlan`, `stage`, `rocCmd`) |
| The keep flavors `keep.roc`, `gates-keep.roc`, `dev-keep.roc` | `build.zig` `keepFlavor`; `scripts/roc-build-app.sh` uses the first two and still makes `ops-keep.roc` |
| The state of the last build | `<app dir>/.boink/<app>.keep`: `on <flavor>` or `off <hash> <reason>`. The hash is of the type text of the copy (top-level type definitions of each module): with the same hash, the next build does not try the lines again and prints nothing |

The line per reload (`kept (N bytes)` or `not kept: <reason>; fresh start`) is D4d: the page reads `keep_status` after `start`, and for a build with no `keep` the reason in `.boink/<app>.keep`. A model with no codec costs one more roc run, once for each type text. The release flavors do not change: the release wasm of todomvc, todomvc and jsbench is byte-identical to master.

Test: `tests/boink/dev_keep/run.sh` (in `zig build boink-test`), with a stand-in for the dev server: `examples/todomvc_l3` gets `keep` and its build saves the model as JSON; `examples/jsbench_l3/app.roc` builds without it, with one line that names `Random.Seed`, and a second run prints no line; an app's own `keep` is left as it is, and its build calls it.

**D4d result (2026-11-24).** Level 3 on the web host: the page keeps the model over a build and over a browser refresh (`docs/DEV-MODEL-KEEP.md` 7.2, Web row).

| Step | Where | What |
|---|---|---|
| Save | `platforms/web/www/dev-client.js`, `pagehide` | When the page goes (a reload after a good build, or a refresh), `keep_save` of the old instance gives the text. The page puts `{build, ok, text}` in `sessionStorage` as `boink-dev-keep` |
| Put | `platforms/web/www/dev.mjs`, `/runtime.js` | The dev server serves `runtime.js` with one line before `start`: the saved text goes to `keep_put`. `runtime.js` itself does not change, so the release copy does not change |
| Load | the check host and the dev host (D4a) | `start` runs `init!`, then `keep.load(text, fresh)`, then mounts |
| Report | `dev-client.js` after the mount | `keep_status`: `kept (N bytes)` or `not kept: <reason>; fresh start`. The reason is `nokeep` when the build has no `keep` (`.boink/<app>.keep`, sent by `zig/boink/src/dev.zig` in each `reload`), else the reason of `keep.load`. The page posts the line to `/__boink/keep`; the server prints it on its stderr, which is boink's terminal. A "not kept" also shows a notice at the top right of the page (`#boink-dev-notice`, `pointer-events: none`, gone after 15 s); it is not the fail overlay |

Level 2 does not change: a markup swap does not reload the page. A page that was not saved (the first page of a tab) prints nothing. A field rename in `Model` gives `not kept: InvalidJson("Missing field: next_num"); fresh start`.

A fix on the way: before the mount, `window.app` is the element with id `app` (the root), so `dev-client.js` could take it for the app. It now waits for `window.app.exports`. Level 2's `applySpecs` used the same wait, so a page whose `hello` came before its mount could load again.

Test: `scripts/dev-web.sh` (`tests/e2e/dev_web.mjs` part 6), 47 checks. The L3 TodoMVC keeps two todos over the build of a fix and over an edit of its view, the terminal says `kept (N bytes)`, no notice shows, a third todo added after the last build is there after a browser refresh, and a field rename in `Model` gives a fresh start, the notice and the terminal line, and the page works under the notice. The template's checks now expect its todos to stay over its builds and over a new page.

**D4e web result (2026-11-25).** The template keeps its todos over a code edit of a handler, on the web host. Test: `tests/e2e/dev_web.mjs` part 7, 4 more checks.

| Step | Check |
|---|---|
| Edit | `new_todo` (the function that the `add_key` handler calls) in the copy of `TodoMvc.boink` gives each new title a `!` |
| Build | The terminal shows one more build, and the page loads again |
| Keep | The todos that were there stay, and the terminal says `kept (N bytes)` |
| New code | A todo added after the reload has the title `new!` |
| Mutant | `keep_put` not called in `platforms/web/www/dev.mjs` line 77, part 7 alone (`DEV_WEB_PART=7 DEV_WEB_TIMEOUT=120 scripts/dev-web.sh`): the build check passes, the 3 other checks fail (the todos stay, the new title, the `kept` line). The full run with the mutant fails 8 checks. The file is restored (`cmp`) |

`DEV_WEB_PART=7` runs part 7 alone (two todos first). The shell lines about the failed build then fail, as parts 1 to 6 did not run. `DEV_WEB_TIMEOUT` sets the node time limit (default 200 s).

An edit of the handler text itself in the markup (for example `onclick={|_| filter = "completed"}`) is level 2: a markup swap with no build, and the todos stay as for any markup edit. So the check edits a function of the script, which needs a build.

**Dev channel (review of 2026-11-24).** Keep SSE on the web and the file poll on the desktop.

| Host | Channel | Why it stays |
|---|---|---|
| Web | SSE from `dev.mjs` and one POST (`/__boink/keep`) | boink sends 3 kinds of message one way (`reload`, `fail`, `specs`), each with the full latest state, and `hello` gives the state on each reconnect, so a lost message changes nothing. Vite needs a WebSocket for two-way messages and RPC; boink does not, and Node has no WebSocket server in its std |
| Desktop | Files (`dev-specs` by tmp and rename, `dev-error`, `dev-state.quit`), a stat poll (50 ms dev host, 200 ms plain host) | The file is the state; a build number guards stale files; no connection or reconnect logic; works on Linux, macOS and Windows; the app keeps stdin |

Next, with the boink side of D3: one message definition in `dev.zig` (a `Msg` union: `reload`, `fail`, `specs`, same build and seq numbers) with two writers, a JSON line to `dev.mjs` and the files for the desktop. Small file fixes: retry the rename of `dev-specs` on a Windows access error; measure save to paint on the desktop (target under 100 ms) and lower the dev poll to 20 ms only if it fails.

Use a socket only when one of these comes true: the host must send boink more than its stderr; the desktop gate fails at a 20 ms poll; or there are more than about 4 message files.

**D3 boink side result (2026-11-24).** `boink dev --host=blitz app.roc [-- app arguments]` (the default host for an app on `platforms/blitz/`). One loop and one message type for both hosts (`zig/boink/src/dev.zig`, `Msg` and `Dev.post`):

| Msg | Web writer | Desktop writer |
|---|---|---|
| `reload` (build N, `nokeep`) | JSON line to `dev.mjs` | `dev-error` emptied; SIGTERM to the app (Windows: `dev-state.quit`), 5 s, then a kill; `dev-specs` deleted; the new exe started with `BOINK_DEV_STATE` and `BOINK_DEV_BUILD=N` |
| `fail` (the report) | JSON line | `dev-error` (no colour codes), by `.tmp` and rename |
| `specs` (build, seq, data) | JSON line | `dev-specs`: `specs <build> <seq>`, a line end, the bytes of `markup.encode(base, new)` (base: the build's own spec), by `.tmp` and rename |

| Part | What |
|---|---|
| Build | `boink build --dev-keep` (no `--opt`, as `scripts/blitz.sh build`) into `<app dir>/.boink/<app>/blitz/next`, renamed to `<app>-dev` (dev host) or `<app>` when the old app ended. A template app gets `--replace-dep main.roc ops_dev.roc` (`pick`), and `keepPlan` swaps it for `ops_keep_dev.roc` |
| Setup | boink writes the 5 desktop flavors (flavor.zig `writeOut`: only a change), then runs `scripts/blitz.sh dev-host` (a template app) or `host` for an app on `platforms/blitz/main.roc`; `--no-host-build` skips that. An app on a `roc-boink-blitz` URL links the bundle's host, which has dev mode, and needs no checkout (test `tests/release/blitz_dev_url_test.sh`) |
| Files | `BOINK_DEV_STATE=<app dir>/.boink/<app>/dev-state`. The staging of `boink build` no longer deletes the `dev-*` files there |
| Terminal | The app's stdout and stderr are boink's, so `[host] dev: model kept (N bytes)` and the swap lines show there; boink adds `started build N` and `build N ended (exit C)` |
| Tests only | `--max-builds=N`: end at the first change that needs a build after N builds (the running app ends with SIGTERM) |

Test: `scripts/dev-blitz.sh <roc>` (headless, `--boink-check --boink-ui`), 21 checks on a copy of `examples/blitz/todomvc` (no `keep`): build 1 on `ops_keep_dev`, 3 todos; an h1 edit gives `specs 1 1` and the host swaps it (no build); a handler edit gives build 2, build 1 ends with exit 0, `dev-specs` is gone, `BOINK_DEV_BUILD=2`, `[host] dev: model kept (251 bytes)`; an h1 edit gives `specs 2 2` against build 2's spec and the host swaps it; the new handler runs; the end stops build 2 with exit 0. Builds 2.9 s each, `markup N with no build` 2 ms, swap under 1 ms. Revert checks: `dev-specs` with build+1 fails 9 checks (`markup 1 is for build 2 ... ignored`); no delete before a start fails 2 checks (`markup 1 is for build 1, this app is build 2: ignored`).

**Dev mode on DVUI and macOS (D3 for dvui and desktop: levels 1 and 2).** `boink dev` takes the platform from the app's platform line (`flavor.appPlatform`, `stage.urlPlatform`; DVUI by its path or URL, `dev.zig` `isDvui`). Both run the Blitz design: the desktop channel (files and a stat poll), `Msg` and `Dev.post`, the restart of the exe with `BOINK_DEV_STATE` and `BOINK_DEV_BUILD`, no host build (the platforms' hosts always have dev mode, reached only through `roc_dev`). `BOINK_DEV_LINK` (tests only) names a script that makes the program from a build's output, for a platform whose path target is an archive (the macOS Linux test host, the DVUI checkout).

| Part | DVUI | macOS |
|---|---|---|
| Roc platform | `main.roc` calls `Host.dev!` in a dev build and provides `roc_keep_save`, `roc_keep_load`; `view_for_host` draws from `main.?ops` in every build | The same; `view_for_host` draws from `ops` always |
| boink | Every DVUI build (0.0.8, D9 of TEMPLATE_TARGETS) has the op list: boink adds `ops: Foo.ops` (from `view = Foo.view`, `main.zig` `dvuiOps`) to the copy's literal; the dev build also gets `dev: {}` and `keep`. `--target=dvui-dev` is a name of the DVUI schema; level 2 runs `boink emit --target=dvui-dev` | `dev: {}` and `keep` in the copy |
| Host | `host/dev.zig`: the kept model in `Engine.start`, the poll of `dev-specs` (`Engine.devSwap`), SIGTERM (on Windows, the quit file `dev-state.quit`) saves the model. The poll also reads `dev-error` for the overlay (`windows.devOverlay`) and the state file's `window main X Y W H` for the window's place. The window loop polls every 50 ms; the script driver's step `dev MS` does the same headless (`--script`, also in the bundle's window host) | `engine/dev.zig` in the adapter (`boink_engine_dev_poll`, `_save`, `_place`); the Swift host (`host/Dev.swift`) restores the window's frame (`window main X Y W H`), polls every 50 ms and quits after the save; the Linux test host's step `dev MS` |
| Tests | `scripts/dev-dvui.sh` (ci `dvui-tpl`): a examples/dvui/counter copy linked with the headless host (`zig build dvui-dev-host`), with a failed build and its fix and the window place; the overlay is drawn in `tests/dvui/apps/devoverlay.txt` (`dvui-test-walk`); `tests/release/dvui_dev_url_test.sh` (`scripts/release-platforms.sh dvui-dev`, and the release check): a `boink new --platform=dvui` app on the release URL | `scripts/dev-macos.sh linux` (ci `macos-linux`) and `mac` (macOS CI job `devmode`) |

Differences from Blitz:

| Item | DVUI | macOS |
|---|---|---|
| Error overlay | A floating window "Build failed" over the main window, with the report's first line and the whole report; an empty `dev-error` closes it | The report shows in the app (`engine/dev.zig`, `dev-error`) |
| "Model not kept" | One line in that window for 5 s | A line in boink's terminal |
| Window place | `window main X Y W H` in the state file; on Wayland SDL gives no position, so only the size is kept | Kept, `boink_engine_dev_place` |

After a swap the render law stops, as on Blitz (the static render is the build's).

### 12.2 Language server

`boink lsp`, the Language Server Protocol over stdio, and a tree-sitter grammar for `.boink`. Both read `.boink` files only: an L3 file is plain Roc and Roc's own tools serve it.

| Feature | Source in boink | Cost |
|---|---|---|
| Diagnostics as you type | P1 to P6 on the open buffer: markup, blocks, names, scopes, handler statements (the messages of section 7). No roc run | A parse for each change; an edit of a component checks its users again |
| Diagnostics on save | `boink check`, with roc's report mapped to the `.boink` line (5.9) | A roc check |
| Completion | Fields of the model and of an item after a dot (the P3 scan of the model alias, Q4); names in scope (4.4); block and directive names; component names and their props | The P3 and P5 tables |
| Hover | The type of a name where P3 knows it; on a hole or a handler, its read or write set (`boink explain`, `docs/BOINK_WRITES.md` W3) | `boink explain` must give its answer as data, not only as text |
| Go to definition | A component, a snippet, a field of the model alias, a function of the script block | The line map |
| Grammar | Highlighting of tags, blocks and directives; holes and the script block as Roc (an injection of the Roc grammar). Editor extensions: Zed (`editors/zed`, the tree-sitter grammar `editors/tree-sitter-boink`) and VS Code (`editors/vscode`, TextMate grammars), each with the version of its Boink release and the boink of that release as its default server | `editors/` |

Limits: types inside a hole expression come from roc, so a type error in a hole shows on save, not as you type. Hover on an expression that P3 cannot type shows nothing.

| Step | Gate |
|---|---|
| L1: the grammar and one editor extension | The examples highlight; the grammar's own tests |
| L2: `boink lsp` with both kinds of diagnostics | Each golden `messages.txt` and `report.txt` case gives the same lines through the server |
| L3: completion, hover with sets, go to definition | A script of requests against `tests/boink/features` |

### 12.3 Allocation gate

Time on a shared machine is noise; the count of allocations for one update is exact. So each scenario that has a hole count gate also gets a limit of allocation calls and requested bytes for the update, in a committed file. The check host gets a counter for each (today it has `stat_write`, the bytes written, which `copies_test` reads; signals doc 7.4; the allocator is `hostlib/alloc.zig`). A count over the limit fails; a limit changes only in a commit that says why (a compiler nightly, a design step).

Why now: the copies that roc-signals has in shipping builds (roc-lang/roc#12957, #13012) are of this kind, and a new nightly can bring one in with no change here. `copies_test` guards one case; this guards each measured scenario. It is the gate for the steps of `docs/BOINK_WRITES.md` section 7 as well.

Built (2026-11-22):

| Part | What |
|---|---|
| Counters | `hostlib/alloc.zig` `ROC_ALLOCS` beside `ROC_BYTES`: Roc's allocation calls and its reallocations, moved or grown in place (the requested bytes: the length, or a reallocation's new length; AR1: whether a reallocation moves depends on the heap's layout, so it does not change the count), in `roc_alloc`/`roc_realloc` (`rocRealloc`) and the erased-callable context (`hostlib/roc.zig`). The check host exports `stat_allocs` and `stat_alloc_bytes`: the calls and bytes of the last update, from the start of its handler (`dispatch`), reply or task write (`applyReply`) to the end of its refresh (`refreshed`), before the debug check, which calls holes again |
| Limits | `tests/e2e/alloc_limits.txt`: `<JOY_OPT>/<scenario> <calls> <bytes>` for the e2e-web builds (`speed`, `size`: the L3 apps) and the boink-e2e build directories (the templates, with and without read sets). `Browser.allocs!` and `TodoPage.allocs!` read the line of the update just done; over the limit fails, and so does no line. `ALLOC_RECORD=1` prints the lines instead |
| Scenarios | TodoMVC add and toggle; jsbench select, swap and append; the outer note (8.1 E7); stress add and "+" in a row, from its first state. Opt speed and size gave the same counts |
| Check | Rerun: the same counts. A limit one call lower fails `add_test` with `AllocsOverLimit` |

What the limits show today: an L3 TodoMVC add makes 5 allocations (224 bytes), the template 8 (320); a jsbench append of 1,000 rows 5,003 (278 KB) in L3 and 3,003 (154 KB) in the template; "+" in a stress row 110 (26 KB) in L3 and 9 (328 bytes) in the template. The outer note costs 166 KB without read sets (the fingerprint, E7) and 44 bytes with them.

### 12.4 Not taken from roux

| Idea | Why not |
|---|---|
| A path hole with no Roc call: the host reads the field at its offset (`roc glue` layouts) | The host does not know the layout of the model (signals doc 6.7), and a lens writes a list in place, so the host could not see a change by comparing pointers. Listed as a later probe in `docs/BOINK_WRITES.md` section 8 |
| The type of a template's input inferred from its tags and written to a file in git | A `.boink` names its model type (4.1) and roc checks the holes against it |
| Fragments rendered alone for a server patch | No server-driven updates here; static render and hydration stay |

