# W0: labels written by hand into the L3 ops

Step W0 of `docs/BOINK_WRITES.md` (section 7). It asks two things before any
label code is written:

1. Do labels pay in L3? The L3 TodoMVC and stress get the labels a named-lens view
   would give, written by hand into their op lists as the masks of M4 (one bit for each
   root field), and run on the sets host of M4. Gate: hole calls fall by 10 % or more,
   and no broken promise in the browser suites.
2. What does a `Str` field in `Attr.On` cost? Gate: 300 bytes in the L3 TodoMVC; over
   that, the handler's labels go in its event name.

Run of 2026-11-22. All sizes are `--opt=size`, release host.

## Result

| Measure | Without labels | With labels | Change |
|---|---|---|---|
| L3 TodoMVC, the 12 steps of `scripts/boink-ops-diff.mjs` | 218 hole calls | 167 | -23 % |
| L3 stress, its 363 steps (300 random clicks, port messages, effects) | 5,706 | 3,498 | -39 % |
| TodoMVC add (`add_test.roc`) | 16 | 13 | |

The DOM and the host counters are the same after each step. On the check host with
sets, the 15 TodoMVC tests and `stress_l3_test.roc` (400 random clicks with the promise
check after each) pass. One wrong label (the `sel` text hole labelled `note`) fails
`stress_l3_test` with "broken promise: read set ...", so the check sees a wrong label.

| `Attr.On` with a `Str` labels field | Size before | After | Cost |
|---|---|---|---|
| L3 TodoMVC | 100,737 | 102,609 | +1,872 B |
| L3 stress | 118,686 | 120,462 | +1,776 B |
| L3 jsbench | 69,245 | 69,497 | +252 B |

Decisions, by the gates of section 7: L3 gets labels (W2 goes ahead), and the field is
over 300 bytes, so a handler's labels travel in its event name (`"input draft"`), split
in `compile.zig`, `TestHost` and `Dvui`.

## What was labelled

The masks are those of the design (section 3.1), each a root field:

| App | Labelled | All |
|---|---|---|
| TodoMVC (`todos` 1, `draft` 2, `filter` 4, `next_id` 8) | the draft input and its handler; the `show`s, the toggle-all box and both counts (`todos`); the filter links and their handlers (`filter`); the add (`draft todos next_id`), toggle-all and clear handlers (`.writes(...)`); the each (keys `todos`) and every item hole and handler (`todos`) | the `switch` on the filter: its branches read the whole model, so it cannot be under a `focus` |
| stress (`rows` 1, `sel` 2, `next` 4, `on` 8, `mode` 16, `a` 32, `b` 64, `note` 128) | the root buttons (`.writes(...)`); the `each_sel` (keys `rows`, selection `sel`) and its items (`rows`, the class also `sel`, the select handler `sel`); the plain each; the `show` (`on`); the switch key (`mode`); the two `focus_keyed` counters (`a`, `b`); the note input; the `sel` text | the "b" branch of the mode switch (it reads the model); subscriptions (L3 has no label carrier for them) |

These are the labels W2 would give with `Lens.named` and `.writes(...)`, if the views
are put under a `focus` of a named lens where they read one field: a probe of what W2
can reach, not of what an unchanged L3 app gets.

## Files

| File | What |
|---|---|
| `todomvc/app.roc`, `stress/app.roc` | Copies of `examples/todomvc_l3/app.roc` and `examples/stress_l3/app.roc` with `ops = \|cx\| Template.lower(view, cx).relabel(label)` and the masks by op index. The `expect` at the end prints the op list with its indexes (`roc test`) |
| `relabel.patch` | `Template.relabel`, which sets the `b` of each op, also in switch branches. Apply it to run the apps; not part of the package |
| `on-str.patch` | The `Str` field in `Attr.On` (`On(event, mode, labels, act)`) for the size check, with `Template.lower` putting it in `b`. Web packages only (`Dvui` and the desktop `Window` not changed) |
| `run.sh` | Builds and runs the comparison and the browser tests (see its header) |

The two apps use forms that W6 removed from `Html` (`on_at`, `on_input_at`, `on_click_at`, `focus_keyed`; docs/BOINK_WRITES.md 5). They are a record of W0: run them at commit `29f8322` or earlier.
