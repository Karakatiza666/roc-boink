# T4 and T4w results: the macOS op stream on Linux

Status: done, 2026-11-25, on master cf2805b. Probes T4 and T4w of `docs/TEMPLATE_TARGETS.md` 5.2. Conditions C1, C3, C5 of `.tmp/macos-arch/comparison.md` and TEMPLATE_TARGETS 1.5.

Evidence labels: [measured] counted by the test; [source: file:lines]; [inferred] reasoning, not run.

## 1. What was run

| Item | Value |
|---|---|
| Test | `experiments/boink-targets/macos-ops/ops_test.zig` (5 tests, all pass) |
| Command | `experiments/boink-targets/macos-ops/run.sh` (zig test, capped: shared lock, 16G, 600 s) |
| Engine | `hostlib/engine` unchanged, as module `engine`; `.tree` output, no sets, no gates, `mount_writes_false = true` (as the DVUI tree host) |
| Recording `H` | one record per output call: TEMPLATE (prototypes from `Tmpl.describe`), CLONE, TEXT, ATTR, PROP, BOOL, STYLE, ON, SUB, UNSUB, MOVE, REMOVE |
| Replayer | applies the records to a retained tree, prints a canonical dump |
| Fake Roc | a function is a number, the model is Zig state; op lists written by hand as `Template.lower` gives them |
| Fixtures | counter; the TodoMVC row of `examples/todomvc_tpl/TodoMvc.boink:60-70` (3 handlers, an `{#if}` edit part); `Html.each_window` [source: packages/html/Html.roc:376-387; packages/core/Lift.roc:279-371], its plan ported from Lift.roc:397-492 |
| Revert check | mutant 1 (replay ignores MOVE): the todos test fails; mutant 2 (replay ignores STYLE, the spacer px): the window tests fail [measured]. Mutants in `.tmp/macos-ops-mut/` |

Gate difference: the T4 gate says "the dump equals `View.render`". Here the reference is a Zig render of the fixture model, and for `each_window` also the rows and spacer values of the Roc expects at packages/html/Html.roc:684-726 (6 states, all equal [measured]). A comparison with Roc `View.render` needs a Roc build of the app: that is the T13 replay test.

## 2. T4: records per step

Counter:

| Step | Total | TEMPLATE | CLONE | TEXT | ON |
|---|---|---|---|---|---|
| mount | 5 | 1 | 1 | 1 | 2 |
| inc, inc, dec | 1 each | 0 | 0 | 1 | 0 |

Todos (TodoMVC row):

| Step | Total | TEMPLATE | CLONE | TEXT | ATTR | PROP | BOOL | ON | MOVE | REMOVE |
|---|---|---|---|---|---|---|---|---|---|---|
| mount (0 rows) | 4 | 1 | 1 | 0 | 0 | 1 | 0 | 1 | 0 | 0 |
| add 1 row | 8 | 1 | 1 | 1 | 1 | 0 | 1 | 3 | 0 | 0 |
| add 1,000 rows | 7,000 | 0 | 1,000 | 1,000 | 1,000 | 0 | 1,000 | 3,000 | 0 | 0 |
| toggle row 500 | 2 | 0 | 0 | 0 | 1 | 0 | 1 | 0 | 0 | 0 |
| edit row 500 (part mounts) | 6 | 1 | 1 | 0 | 1 | 1 | 0 | 2 | 0 | 0 |
| blur row 500 (part goes) | 2 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 1 |
| destroy row 500 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 |
| move last row to front | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 0 |

SUB, UNSUB and STYLE are 0 in both fixtures. The dump equals the reference after every step [measured].

## 3. C1 and C5: ops per mount

| Mount | Rows | Records | CLONE | Hole writes after the CLONE | of them a default value ("" or false) | ON | ON share |
|---|---|---|---|---|---|---|---|
| 1 todos row (first: with its TEMPLATE) | 1 | 8 | 1 | 3 | 2 | 3 | 37.5 % |
| 1,000 todos rows | 1,000 | 7,000 | 1,000 | 3,000 | 2,000 | 3,000 | 42.9 % |
| edit part of 1 row | 1 | 6 | 1 | 2 | 0 | 2 | 33.3 % |
| window rows, scroll by a full window (39 rows) | 39 | 271 | 39 | 78 | 0 | 78 | 28.8 % |

Order in a mount: CLONE, then every hole of the block, then every ON, then SUB, then the slots [source: hostlib/engine/engine.zig:900-906]. So the mount writes and ONs of a block always come directly after its CLONE.

What the adapter can fold [inferred from the order above; the counts are measured]:

| Form | Records for 1,000 todos rows |
|---|---|
| today | 7,000 |
| C5: ON folded into CLONE | 4,000 |
| C5 and the mount writes folded into CLONE (an INST with the hole values) | 1,000 |

Verdicts:

| Condition | Verdict | Numbers |
|---|---|---|
| C1 (mount churn) | Confirmed: needed. Each row mount is CLONE then 3 hole writes on the new nodes; 2 of the 3 write a default value. An applier that makes views at CLONE changes each new view 3 times | 3,000 hole writes for 1,000 rows; 78 for a 39-row window scroll |
| C5 (ON per mount) | Confirmed: needed. One ON per handler per mounted block; the ON carries only the block handle, the handler index and the node, which the template and the CLONE already give | 3 ON per todos row, 3,000 of 7,000 records (42.9 %); 2 ON per window row (Lift's `focusin`/`focusout` pin, Lift.roc:318-339) |

## 4. T4w: `each_window` over 100,000 rows

Today (`Html.each_window`: rows of 10 px, box 300 px, overscan 4, stripe 2). One run, capped; no cap hit [measured].

| Step | start | rows in sight | len | Records | CLONE row | CLONE spacer or filler | REMOVE | ON | STYLE px writes | top spacer | bottom spacer |
|---|---|---|---|---|---|---|---|---|---|---|---|
| mount | 0 | 35 | 100,000 | 220 | 35 | 1 | 0 | 71 | 3 | 0px | 999650px |
| scroll 500000 | 49,996 | 39 | 100,000 | 271 | 39 | 0 | 35 | 78 | 2 | 499960px | 499650px |
| scroll 500010 (1 row) | 49,997 | 39 | 100,000 | 10 | 1 | 0 | 2 | 2 | 2 | 499970px | 499640px |
| scroll 500050 (4 rows) | 50,001 | 39 | 100,000 | 30 | 4 | 0 | 4 | 8 | 2 | 500010px | 499600px |
| scroll 999700 (end) | 99,966 | 34 | 100,000 | 247 | 34 | 1 | 39 | 68 | 3 | 999660px | 0px |
| insert at 10 (above) | 99,966 | 35 | 100,001 | 6 | 1 | 0 | 0 | 2 | 0 | 999660px | 0px |
| insert at 99,969 (in sight) | 99,966 | 36 | 100,002 | 6 | 1 | 0 | 0 | 2 | 0 | 999660px | 0px |
| remove at 10 (above) | 99,966 | 35 | 100,001 | 1 | 0 | 0 | 1 | 0 | 0 | 999660px | 0px |
| remove at 99,969 (in sight) | 99,966 | 34 | 100,000 | 1 | 0 | 0 | 1 | 0 | 0 | 999660px | 0px |
| focusin, scroll back (row pinned below) | 49,996 | 39 + 1 | 100,000 | 273 | 39 | 1 (gap) | 33 | 78 | 3 | 499960px | 310px |
| focusout | 49,996 | 39 | 100,000 | 3 | 0 | 0 | 2 | 0 | 1 | 499960px | 499650px |
| filter: every 3rd row | 33,334 | 0 | 33,334 | 41 | 0 | 0 | 39 | 0 | 2 | 333340px | 0px |

Variant (no code change: the same Lift code with `row = 1`, `stripe = 1`, and a scroll event in rows: "first-row visible-rows"):

| Step | start | rows in sight | Records | CLONE row | CLONE spacer or filler | REMOVE | ON | top spacer | bottom spacer |
|---|---|---|---|---|---|---|---|---|---|
| mount | 0 | 35 | 217 | 35 | 0 | 0 | 71 | 0px | 99965px |
| scroll 50000 | 49,996 | 39 | 271 | 39 | 0 | 35 | 78 | 49996px | 49965px |
| scroll 50001 (1 row) | 49,997 | 39 | 9 | 1 | 0 | 1 | 2 | 49997px | 49964px |
| scroll 99970 (end) | 99,966 | 34 | 245 | 34 | 0 | 39 | 68 | 99966px | 0px |
| focusin, scroll back (pinned) | 49,996 | 39 + 1 | 273 | 39 | 1 (gap) | 33 | 78 | 49996px | 31px |
| filter: every 3rd row | 33,334 | 0 | 41 | 0 | 0 | 39 | 0 | 33334px | 0px |

The other steps of the variant have the same counts as today. Both runs: the replayed rows equal the reference rows in sight after every step [measured].

### Op form today

| Table needs | In the records today? |
|---|---|
| start index | no. Only as a px string in a STYLE hole `height` of the top spacer (`first * row` px, Lift.roc:357). The row height is in the model, not in the ops |
| row count in sight | only by counting the row blocks between the spacers; fillers (stripe) and gap spacers are blocks of the same each (Lift.roc:349-350, 361) |
| total length | no. Only as px in the bottom spacer (Lift.roc:362-369) |
| no false rows | no. 0 or 1 filler `div` per scroll (stripe 2), and a gap `div` plus fillers when a focused row is pinned |
| index of an insert or remove outside the window | no. An insert above the window is a CLONE at the top (or a CLONE and a REMOVE); the spacers do not change when the window is at the end |

### C3 verdict

| Question | Answer |
|---|---|
| Do the ops give a start index and a count, with no px spacers? | No (today). 2 or 3 px writes per scroll, filler and gap elements in the row list |
| With `row = 1` and `stripe = 1` (variant)? | Nearly: the top spacer is the start index and the bottom spacer is the rows after, both with a `px` suffix; no fillers; count = row blocks between the spacers; len = top + count + bottom. The gate "no px value" still fails on the suffix and the attribute name `height` |
| Is a core change needed for the strict form? | Yes, small: see section 5, change E1 |

## 5. Proposed changes for T13 and T14

| # | Change | Where | Kind | Owner | For |
|---|---|---|---|---|---|
| A1 | Fold ON into CLONE: keep the template's handler list (node ref, event) in the TEMPLATE record; CLONE gets the block handle in field d, set from the first `H.on` of that block (it follows the CLONE, engine.zig:904); drop the ON records | `platforms/macos/engine/` | adapter only | this session (T13) | C5: 3,000 to 0 ON for 1,000 rows |
| A2 | Fold the mount hole writes into the CLONE as an INST with a values array: buffer the writes between a CLONE and the next CLONE (or the end of the batch) whose node is in the block's range | `platforms/macos/engine/` | adapter only | this session (T13) | C1: 7,000 to 1,000 records for 1,000 rows |
| A3 | Make views at batch end or on the table's first request for the row, not at CLONE | `platforms/macos/host/Applier.swift` | adapter only | this session (T14) | C1 |
| A4 | Table form with no core change: `Mac.list_window` sets `row = 1` and `stripe = 1`; the Swift scroll handler sends "first-row visible-rows"; `Mac.window_rows` makes the spacer a schema element (for example `table_spacer` with a `rows` hole); the adapter takes the spacer values as start and after (strip `px`) and the row blocks between as the rows, so a table gets `numberOfRows = top + count + bottom` | `packages/macos/Mac.roc`, `platforms/macos/engine/`, Swift | adapter and vocabulary | this session (T11, T13) | C3 (all but the `px` suffix) |
| A5 | After a change of the row count (filter, remove), the Swift host sends a scroll event with the clamped first row. Today a filter that makes the list shorter than the scroll offset gives 0 rows in sight until the next scroll event (the browser does this clamp and event itself) | Swift, T14 | adapter only | this session (T14) | C3 |
| A6 | An insert or remove outside the window gives no index: the table uses `noteNumberOfRowsChanged` and reloads the rows in sight, or `reloadData` above 64 changes (as upstream, comparison.md) | Swift, T14 | adapter only | this session (T14) | C3 |
| E1 | Strict table form (no px value): `Lift.each_window` computes the spacer values in rows, and `Html.window_rows` converts to px. Places: `gap_px` Lift.roc:344-348, `top` Lift.roc:357, `bottom` Lift.roc:362-369, the fillers Lift.roc:361 (a stripe of 1 gives none). For example a `Lift.each_window_rows` with the spacer text in rows, and `each_window` as it with `n * row` px, so that the web and desktop output stays byte-identical (check web wasm size) | `packages/core/Lift.roc`, `packages/html/Html.roc:386-387` | core | the desktop/core session agrees first (T4w gate) | C3 strict |
| E2 | None in `hostlib/engine` | - | - | - | C1, C5 need no engine change |

Recommendation [inferred]: A1, A2, A3 in T13/T14. For C3, A4 to A6 first (no shared file); E1 only if the `px` suffix is not accepted.

## 6. Limits

| Limit | Note |
|---|---|
| Fixtures by hand | the op lists follow `Template.lower` [source: packages/core/Template.roc:103-150]; a Roc build is not used |
| No sets, no gates, no labels | the boink `.boink` output has labels; with sets a refresh calls fewer holes, but the mount counts are the same (a mount forces every hole, engine.zig:868) [inferred] |
| Reference render | a Zig render of the model plus the Html.roc expects, not Roc `View.render` |
| `mount_writes_false = true` | with false, a todos row has 1 write fewer (the false `checked`) |
