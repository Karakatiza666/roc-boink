# Boink: a keyed table with sorted and filtered views, as a package

Status: design and step plan, 2026-11-26. No source is changed. It answers row 6 of `docs/BOINK_COMPARISONS.md` 2.9 (compare doc) and the "keyed table" row of `docs/BOINK_WRITES.md` section 8 (writes doc). Step prefix: TB. Probe: `.tmp/tables/` (not committed).

Labels: [source] read at path:line; [measured] run here (section 2.1); [inferred] reasoning, not checked. "RS" is roc-signals at `57a4137` (`.tmp/roc-signals/design.md`). "consolidate doc" is `docs/BOINK_CONSOLIDATE.md`.

## 1. Decision

| Point | Decision |
|---|---|
| What | A package `packages/table`: a type `Table(k, v)` (rows by key, with a short log of its last writes) that the user keeps in a field of the one model, and a view site that shows a sorted, filtered and windowed part of it |
| Writes | Plain functions in a plain handler: `\|m\| { ..m, orders: m.orders.insert(o.id, o) }`. A handler stays `s -> s`. The table records which keys changed; nothing else reports |
| Views | Each view is a derived place (`computed`, O5, consolidate doc 11) that keeps its own ordered index in the block. After a write that reaches the table, it reads the table's log and moves only the changed keys: O(c log n) for c changed keys |
| Engine work | The view gives the engine an edit answer (the edit grammar of writes doc 3.4) in place of the window's keys. So a write costs no keys call and refreshes only the changed rows in the window |
| Core and engine support | Two small items: an incremental `computed` (the step gets the old value; on the O5 `Derive` variant, no extra engine work) and the edit answer of an each (engine) |
| Templates | `{#table orders by={cheap} query={min} window={win} as o} ... {/table}` |
| Size when not used | 0 B in the app (the package is not imported). The engine part of the edit answer is in every host [inferred: +150 to +400 B] |
| When | After K2 (the view needs O5). The build waits for the user's choice (Q4); the writes doc 8 trigger is an app with a list over 100k items |

## 2. Today

| Fact | Where |
|---|---|
| `examples/tables_l3/app.roc` is about HTML table parsing (implied `tbody`), not a data table. No table type exists | [source] `examples/tables_l3/app.roc:13-17` |
| `examples/biglist_l3`: 100,000 rows in `Html.each_window` over a stored list; no sort, no filter | [source] `examples/biglist_l3/BigList.roc:5-24`, `app.roc:10-17` |
| `each_window` reads `lens.read(s)` in its plan, its keys, and in the `get` of every item hole (`row_at` calls `plan(s)`). Over a computed lens (filter and sort) each of these reads computes the whole list again | [source] `packages/core/Lift.roc:278-290`, `:349` |
| `each_computed` and `each_window` have no stored mark: every write that overlaps their label is a keys call and a reconcile | [source] writes doc `:159`, `:503`; `packages/core/Lift.roc:122-123` |
| Edit reports (`Ctx.edit!`, kind 10) apply only to a stored each whose `=` label the handler names; replies and task writes cannot report | [source] `packages/core/Ctx.roc:164-169`; `hostlib/engine/engine.zig:1418-1420`, `:1435`; writes doc 3.4 |
| Reports carry no list name: all reports of a run go to every stored each that the handler's `=` labels reach | [source] `hostlib/engine/engine.zig:1372-1419` |
| Templates: a derived index list `{#each todos.keep_if(f)}` keeps source indexes in the host; the keys hole runs the filter over the whole list, O(n), after each write to the source | [source] `docs/TEMPLATES_DESIGN.md:492-504` |
| Templates have no windowed each | [source] `zig/boink/src/parse.zig`, `gen.zig`: no `window` form |
| E4: a derived value is computed again from nothing; accepted | [source] `docs/BOINK_SIGNALS.md:907` |
| Planned `computed` (O5): a derive op 16 keeps a table of reader closures over its value in the block; readers wake only when the value changed | [source] consolidate doc `:844-864`, `:953-972` |

### 2.1 Cost of a sorted, filtered 100k-row view today

Probe `.tmp/tables/probe/`: 100,000 rows `{ id, price }`; the view keeps `price >= min` (50,000 rows) sorted by price, then id, in `Html.each_window` (24 px rows, 240 px box: 15 rows mounted). `computed`: the lens filters and sorts on each read (the only way today). `stored`: the rows are kept sorted in the model (the ideal index; its insert appends, so it shows the engine cost, not a correct sort). Web host, `--opt=speed`, headless Chromium. `ms` is `app.stats.ms` (host and DOM work of the update, no law check).

| Number (per update, 10 steps: tick, insert, update, remove, filter x2, insert, update, remove, tick) | computed | stored |
|---|---|---|
| Hole calls (check host) | 51 every step | 51 every step |
| Keys read (check host, `stats.keys`) | 16 every step | 16 every step |
| `stats.ms`, release host | 201 to 266 (median about 220) | 0.0 to 1.2 |
| `stats.ms`, check host | 166 to 225 | 0.0 to 1.2 |
| Mount, page load to first row (check host) | 504 ms | 53 ms |
| Render law (check host) | ok, 11 checks | ok, 11 checks |
| Release wasm, `--opt=speed` | 193,547 B | 191,944 B |

| Finding | Label |
|---|---|
| The probe handlers state no labels, so each write is "all": the same 51 calls (15 rows x 2 holes, spacers, fillers, the keys hole) in both modes, even for `tick`, which writes a field the list does not read | [measured] |
| The 51 calls cost about 220 ms with the computed lens and under 1 ms with the stored list. The difference is the filter and sort, run again in each call: 51 x (filter of 100,000, sort of 50,000) [inferred from the equal call counts; `Lift.roc:280`, `:282`] | [measured] times; [inferred] cause |
| With labels (`.writes("rows")`) a `tick` would skip the list; a write of `rows` would still pay the 51 recomputes. So labels alone do not fix it | [inferred] |
| The goal of TB: the stored column's cost (under 1 ms) with a correct sorted, filtered view, and fewer calls (only changed rows) | - |

## 3. Design

### 3.1 The table value

```roc
Table(k, v) :: { rows : Dict(k, v), stamp : U64, log : List({ key : k, before : [Absent, Was(v)], after : U64 }) }
```

| Part | Rule |
|---|---|
| `rows` | Rows by key, through the key's own `is_eq` and `to_hash`. No order of its own: an order is a field that a view sorts by (as RS) |
| `stamp` | Changes at each write: a 64-bit mix of the old stamp, the key and the operation. Two histories that diverge get different stamps [inferred: a collision is about 2^-64 per compare] |
| `log` | One entry per key write: the row before and the stamp after. Bounded: past `max(64, len / 8)` entries the oldest half goes. A view whose stamp is no longer in the log rebuilds |
| `==` | Rows only (a hand-written `is_eq`): the log and the stamp are not part of the value's meaning |
| keep codec (D4) | Rows only. A load gives a new stamp, so every view rebuilds at mount, as it does anyway |
| Operations | `empty`, `from_list(List(v), (v -> k)) -> Try(Table(k, v), [DuplicateKey(k)])`, `insert`, `put`, `update`, `remove`, `get`, `contains`, `len`, `to_list`, `fold`, `update_all` (one "whole" entry: views rebuild). An `update` or `remove` of a missing key changes nothing (as RS) |

### 3.2 How a handler changes it

| Writer | Form | Labels |
|---|---|---|
| Template statement | `orders = orders.insert(o.id, o)`, or `o.price = e` in a `{#table}` row | boink: `orders` (the path), as for any field |
| L3 handler | `on_click(\|m\| { ..m, orders: m.orders.remove(k) }).writes("orders")` | As today |
| Row handler (L3 or template) | Writes through the row's zoom: `get` is `rows.get(key)`, `over` is `update(key, f)` | The table's label |
| Reply, task write | The same plain functions | Their own write set (`docs/BOINK_TASK_WRITES.md`); the log makes them exact too |

No `=` mark, no `on_edit`, no report call: the edits are in the value, so any writer is exact. The model is unique in a handler, so `Dict.insert` and the log append work in place [inferred: as `copies_test` shows for lists, signals doc 7.4; gate TB4 allocs].

### 3.3 Views

| Part | Design |
|---|---|
| Plan | `Table.plan : (q, v -> Bool), (v -> o) -> Plan(q, k, v, o) where [o.order_relative_to ..., k.order_relative_to ...]`. The order is total: the sort value, then the key (as RS `Engine.sort_by`) |
| Query | Data from the model, `s -> q`, compared with `==`. A changed query rebuilds. Functions are never in the model |
| Index | Kept by the view's block, not in the model: entries `{ sort : o, key : k }` in chunks of at most 256 (RS `Seq`). Each entry holds its sort value, so a search never reads a row |
| Step after a write | Find the view's stamp in the table's log; for each later entry: remove `(sort(before), key)` if it was kept, insert `(sort(row), key)` if it is kept now. O(c (log n + 256)). No stamp found, a "whole" entry, a new query, or c > n / 8: rebuild, O(n log n) |
| Window | The window of `Lift.each_window` (`Lift.Window`, its focus pin and stripe), with the length from the index count. A scroll is a write of the window, so the same step gives its edits |
| Edit answer | The step compares the old and the new window keys (O(window)) and gives the each one edit script: `remove`, `insert` with the new keys, `move`, and `update` for window rows whose key is in the log. No keys call; only the `update` rows refresh |
| Rows | An item reads its row by key, `rows.get(k)`: O(1). The spacers read the index count |
| Memory | The old reader table holds the old index until the host drops it, so the step shares it: a write copies the outer chunk list and one chunk, O(n / 256 + 256) entries [inferred; RS has the same growth, its #12957]. Gate TB4 bounds the bytes per edit |
| Where it lives | An incremental `computed` (3.4): its value is the index, the window keys and the edit answer; its readers are the each, the spacers and a count. A step that changes nothing gives `Same`: no reader wakes |

Per write that reaches one view (n rows, c changed keys, w window rows) [inferred, gate TB4]:

| Work | Today (computed lens) | With TB |
|---|---|---|
| Filter and sort | O(n log n) for each read: plan, keys and every item hole | O(c log n), once |
| Keys call | 1, O(n log n) | 0 (edit answer, O(w)) |
| Item hole calls | Every mounted row whose holes read the written path | The `update` rows only |
| DOM | Changed rows only | The same |

### 3.4 Support in core and the engine

| Item | Change | Owner |
|---|---|---|
| Incremental `computed` | `View.computed_step : (s -> k), (k, s -> Try(k, [Same])), (k -> View(s)) -> View(s)`: mount uses the first function, a refresh the step with the old value. O5's `Derive` variant already holds its value in the next `Derive` (consolidate doc `:848`), so this is a lowering in `View`, with no engine change [inferred] | desktop session |
| Edit answer | An each op with a mark gets its edits from a reader of its derive's table in place of a keys call. The engine feeds them to `addEdit` and `applyEdits` (`engine.zig:1382`, `:1435`) for that slot only, stored mark or not. `View.render`, `TestHost` and the check host's verify use the full window keys, so a wrong edit answer fails the render law | desktop session |
| Window plan | `Lift.win_plan`, `win_keys`, `win_role` (`Lift.roc:401-493`) take a length and a key at an index, not a `List`, so the package and `each_window` share them | desktop session |
| Labels, sets, H1, H3 | Nothing new: the table is one path; the derive's place bit is O5's | - |

### 3.5 L3 API and template syntax

```roc
cheap : Table.Plan(U64, U64, Order, U64)
cheap = Table.plan(|min, o| o.price >= min, |o| o.price)

Table.view([attr("id", "list")], orders_lens, |m| m.min, cheap, win_lens, row_view)   # windowed
Table.view_all(orders_lens, |m| m.min, cheap, row_view)                               # every kept row
Table.count(orders_lens, |m| m.min, cheap, |n| text("${n.to_str()} orders"))        # rows kept
```

```
<script>
  Model : { orders : Table(U64, Order), min : U64, win : Html.ListWindow }
  cheap = Table.plan(|min, o| o.price >= min, |o| o.price)
</script>
{#table orders by={cheap} query={min} window={win} as o}
  <div class="row">{o.id} {o.price} <button onclick={|_| o.price = o.price + 1}>+</button></div>
{:else}
  <p>No orders</p>
{/table}
```

| Rule | Detail |
|---|---|
| Key | The table's key; no `(key)` in the block. The engine key text is `k.to_str()` (Q2) |
| `window=` | Optional. Without it, every kept row (`view_all`) |
| Row writes | `o.f = e` is `orders = orders.update(key, \|o\| { ..o, f: e })`, label `orders` |
| How boink knows `orders` is a table | The Model field's type text from its own script scan (L0, consolidate doc 13), the source that L1 uses |
| `boink explain` | Lists the view, its query read set and its derive place |

The user's signatures hold `Table(k, v)`, a data type of a package, as `Html.ListWindow` is in `BigList.Model` today [source: `examples/biglist_l3/BigList.roc:14`]. No handle, no lens type, no cell.

### 3.6 Package boundary and size

| Item | Where | Size |
|---|---|---|
| `Table`, `Plan`, the chunked index, the step, `view`, `view_all`, `count` | `packages/table/` (new) | 0 B unless imported; when used [inferred: +6 to +10 KB at `--opt=size`: `Dict`, the chunks, the step, a second lowering copy] |
| `View.computed_step`, the window plan by length | `packages/core` | [inferred] under 300 B for an L3 app that does not use it |
| Edit answer | `hostlib/engine` | [inferred] +150 to +400 B in every host |
| `{#table}` | `zig/boink` | 0 B in apps without it |

## 4. Compared with roc-signals

| RS item [source: RS `design.md:834-1083`] | Here |
|---|---|
| A table is a store cell; rows by key; `insert`, `put`, `replace`, `update`, `remove`, `update_all`, `from_list` with `DuplicateKey` | Copied, as a value in a model field, not a cell |
| Changes of the last writing turn, a count, a recording phase, rearm at turn end | Not copied: Boink has no turns or cells. A bounded log with stamps does the same job with a pure value |
| Query as data, plan as functions; total order with key tie-break | Copied |
| Ordered keys in chunks; entries carry the sort value | Copied (RS `platform/Seq.roc`) |
| Window `{ start, count }` in the site | Boink's `Lift.Window` (px, focus pin, stripe): already built and tested on web and desktop |
| A row is handed a `State` of its key | A zoom (get by key, `update` by key): composes by lens, no handle type |
| Typed keys, never text | The engine keys each items by `Str`. The index keeps typed keys; text is made only for mount and inserts |
| `table_view_counted` | `Table.count`, a reader of the index count |
| Rebuild on missed writes, whole rewrite, new query, or large changes | Copied |
| `Table.inverse`, `apply` (undo) | Not in TB (Q5) |
| A keyed write that grows with the table in the size build (RS #12957, `d5fc9d8`) | Gate TB4: allocation bytes per edit at 10k and 100k rows |

## 5. Rejected

| Alternative | Why not |
|---|---|
| Keep `each_computed` or a computed lens, and make the filter faster | Still O(n log n) per read, and `each_window` reads it in every item hole (2.1) |
| The index in the model, with the plan inside the table | Functions in the model: no `==`, no keep codec (D4) |
| The index as more model fields that each handler keeps up to date | The user keeps fields in step; rejected for edits in writes doc 3.4 for the same reason |
| Handler reports (`on_edit`, boink statements) for views | Replies and task writes cannot report (writes doc 3.4); a report has no list name, so two views of one table cannot get two scripts (2) |
| The index in the host (Zig) | The engine would need the sort values: a typed value across the boundary (K0b rejected O4 for this) |
| In core | Writes doc 8: a package. Core and apps that do not use it stay as they are |
| A store cell and turns as in RS | Free-standing cells break the one-model rule (writes doc 10) |

## 6. Steps

Gate words as in consolidate doc 6.2 ("sizes", "calls", "allocs", "web", "desktop", "goldens"). [E] a step in `hostlib/engine`, [C] in `packages/core`.

| Step | Work | Files | Owner | Gate | Depends on |
|---|---|---|---|---|---|
| TB0 | The 100k example and its test on today's code: `examples/table100k` (rows `{ id, price, name }`, `min` query, sort by price, a window; buttons insert, update in place, update that moves, remove, filter, scroll) with `each_window` over a computed lens; the test records keys, hole calls and `stats.ms` per step as the baseline | `examples/table100k/`, `tests/e2e/table100k_test.roc`, `tests/e2e/parts.txt` | desktop session | Baseline numbers in this doc (2.1 again, on the real example); render law holds | - (no held file) |
| TB1 [C] | `View.computed_step` (3.4) on O5's `Derive`; `View.render` and `TestHost` run it from nothing | `packages/core/View.roc`, `Lift.roc`, `TestHost.roc` | desktop session | Unit test: a step that counts its calls runs once per write that reaches it, and gives `Same` with no reader call; render law; sizes: at most +300 B for an L3 app without it | K2 |
| TB2 [E][C] | The edit answer (3.4): an each op mark, the edits from a derive reader, `applyEdits` for that slot; the check host verifies against the full keys; the window plan by length | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig`, `packages/core/Template.roc`, `Lift.roc`, `TestHost.roc` | desktop session | Unit tests (insert, remove, move, update, rebuild); a mutant that drops an `update` fails the render law on the check host; `each_window` output byte-identical on web and desktop; sizes: at most +400 B per host (Q1); calls; allocs; web; desktop; DVUI | TB1 |
| TB3 | `packages/table`: `Table`, the log and stamp, `Plan`, the chunked index, the step, `view`, `view_all`, `count`; `is_eq` and the codec on rows only | `packages/table/` (new) | desktop session | `roc test`: after random edits (200 seeds, 300 steps each, step-limited) the incremental index equals a rebuild, and the edit answer applied to the old window gives the new one; a stamp that left the log rebuilds; `DuplicateKey` | TB2 |
| TB4 | TB0's example on the package; the gate run | `examples/table100k/`, `tests/e2e/table100k_test.roc`; desktop: `tests/blitz/` script | desktop session | Per edit (insert, update, move, remove, scroll): 0 keys calls; hole calls at most (rows in `update` and `insert`) x holes per row + spacers + count; `stats.ms` under 1 ms on web release; allocation bytes per edit at 100k at most 2 x those at 10k and under 16 KB; filter change: one rebuild; render law on every step; live 0 at exit; wasm size of the example stated; web; desktop | TB3 |
| TB5 | boink `{#table ... by= query= window= as o}` with `{:else}`, row writes, `boink explain`, LSP; the template copy of the example | `zig/boink/src/{parse,gen,scope}.zig`, `lsp_analyze.zig`, goldens `tests/boink/table`, `err_table_*` | boink session | Goldens; boink-lsp-test; the template example passes TB4's test with the same calls | TB4, K3, L1 |
| TB6 | Docs: writes doc 8 row (done by TB), signals doc E4 note, README "Precompiled hole tracking" limits, `packages/table` docs, CHANGELOG | docs | desktop session | Links and line numbers checked | TB5 |

## 7. Open questions (each with a default)

| # | Question | Default |
|---|---|---|
| Q1 | The edit answer is engine code in every host (+150 to +400 B, inferred). Accept it in every host, or put it under a flavor axis? | Every host, gate +400 B. It is the general form of "a computed list that knows its edits", which `each_computed` may use later |
| Q2 | The engine keys items by `Str`. Make the key text with `k.to_str()`, or take a key function as `each` does? | `where [k.to_str : k -> Str]`; the index keeps the typed key |
| Q3 | Log bound | `max(64, len / 8)` entries; past it, the oldest half goes |
| Q4 | When to build | TB0 now (no held file); TB1 to TB6 after H3 (order 11), unless an app needs a list over 100k rows first (writes doc 8) |
| Q5 | Undo (`Table.inverse` and `apply`, as RS) | Not in TB; a later step if an app asks |
| Q6 | Template block: `{#table}`, or `{#each orders.view(cheap)}` | `{#table}`: a table view has a query and a window that an `{#each}` does not have |
| Q7 | Move TodoMVC's filtered list to a table | No: the table is for large lists; `keep_if` on a few items costs less code |

## 8. For BOINK_CONSOLIDATE.md

Rows for 6.2 (after the BM rows):

```
| TB0 | The 100k example `examples/table100k` on today's code (`each_window` over a computed lens) and `tests/e2e/table100k_test.roc`: keys, hole calls and `stats.ms` per step as the baseline (docs/BOINK_TABLES.md 2.1, 6) | `examples/table100k/`, `tests/e2e/` | Baseline recorded in docs/BOINK_TABLES.md; render law | - |
| TB1 [C] | `View.computed_step` (incremental computed) on O5's `Derive` (docs/BOINK_TABLES.md 3.4) | `packages/core/View.roc`, `Lift.roc`, `TestHost.roc` | A step runs once per write that reaches it, `Same` wakes no reader; render law; sizes at most +300 B for an L3 app without it | K2 |
| TB2 [E][C] | The edit answer of an each: edits from a derive reader in place of a keys call; the check host verifies with the full keys; the window plan by length | `hostlib/engine/compile.zig`, `engine.zig`, `compile_html_test.zig`, `packages/core/Template.roc`, `Lift.roc`, `TestHost.roc` | Unit tests; a mutant that drops an `update` fails the render law; `each_window` byte-identical; sizes at most +400 B per host; calls; allocs; web; desktop; DVUI | TB1 |
| TB3 | `packages/table`: `Table` (rows, log, stamp), `Plan`, chunked index, step, `view`, `view_all`, `count` | `packages/table/` | `roc test`: incremental index equals a rebuild after random edits (200 seeds x 300 steps, step-limited); edit answers replay | TB2 |
| TB4 | The 100k example on the package; the gate run | `examples/table100k/`, `tests/e2e/`, `tests/blitz/` | Per edit: 0 keys calls, hole calls only for changed window rows, `stats.ms` under 1 ms (web release), bytes per edit under 16 KB and at most 2 x the 10k figure; render law; live 0; web; desktop | TB3 |
| TB5 | boink `{#table ... by= query= window= as o}` (boink session) | `zig/boink/src/{parse,gen,scope,lsp_analyze}.zig`, goldens | Goldens; boink-lsp-test; the template example passes TB4's test | TB4, K3, L1 |
| TB6 | Docs: writes doc 8, signals doc E4, README limits, CHANGELOG | docs | Links checked | TB5 |
```

Row for 6.1 (after order 10):

```
| 11 | TB0 to TB6 | desktop (TB0 to TB4, TB6), boink (TB5) | TB0 any time (no held file). TB1 needs K2; TB2 changes `engine.zig` and `compile.zig`, so it comes after H3; TB5 after K3 and L1. Earlier only if an app needs a list over 100k rows (writes doc 8) |
```
