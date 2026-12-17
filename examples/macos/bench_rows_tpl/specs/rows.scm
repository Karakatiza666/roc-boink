; Step M17: the rows benchmark's scenarios of docs/BOINK_MACOS_HANDOVER.md 3.3, one pass each,
; as counts. `expect-appkit COUNTER MIN MAX` is the AppKit work since the last action (the Mac
; runner counts it; the Linux test host has no AppKit, passes the AppKit counters and counts
; `ops` and `handler`, the records). C1: views are made for the rows in sight (`makeView`
; stays near the views in sight at 1,000 rows), WN: `numberOfRows` is the list length (no
; filler row), C5: no HANDLER record per row (`handler`). A batch of more than 64 row changes
; is one reload of the table (`reload`), not one update for each row. The times of each
; action (engine, apply, layout) are printed by the Mac runner and recorded in
; tests/macos/bench.md; they are not judged.
(test "bench-rows"
  (setup
    (app "examples/macos/bench_rows_tpl/app.roc" macos))
  (steps
    (expect-visible (text "0 rows"))
    ; Create: 1,000 rows mount in one batch.
    (click (role button :name "Create"))
    (expect-visible (text "1000 rows"))
    (expect-count (css "row") 1000)
    (only macos (expect-rows (css "list" :nth 0) 1000))
    (only macos (expect-views (css "list" :nth 0) 1 40))
    (only macos (expect-appkit makeView 1 40))
    (only macos (expect-appkit constraints 1 120))
    (only macos (expect-appkit reload 1 1))
    (only macos (expect-appkit insertRows 0 0))
    (only macos (expect-appkit removeRows 0 0))
    (only macos (expect-appkit moveRow 0 0))
    (only macos (expect-appkit handler 0 0))
    (only macos (expect-appkit ops 3000 3100))
    ; Type 1 character in a field with 1,000 rows: the rows are not touched.
    (fill (css "text-field" :nth 0) "a")
    (only macos (expect-appkit makeView 0 0))
    (only macos (expect-appkit constraints 0 0))
    (only macos (expect-appkit insertRows 0 0))
    (only macos (expect-appkit removeRows 0 0))
    (only macos (expect-appkit reload 0 0))
    (only macos (expect-appkit stringValue 0 2))
    (only macos (expect-appkit ops 0 2))
    ; Replace all 1,000 rows (new keys): one reload.
    (click (role button :name "Create"))
    (expect-visible (text "1000 rows"))
    (expect-visible (text "Row 1000"))
    (only macos (expect-rows (css "list" :nth 0) 1000))
    (only macos (expect-views (css "list" :nth 0) 1 40))
    (only macos (expect-appkit makeView 1 40))
    (only macos (expect-appkit reload 1 1))
    (only macos (expect-appkit insertRows 0 0))
    (only macos (expect-appkit removeRows 0 0))
    (only macos (expect-appkit ops 3900 4100))
    ; Update every 10th row: texts change, no row is added or removed.
    (click (role button :name "Update"))
    (expect-visible (text "Row 1000 !"))
    (only macos (expect-appkit makeView 0 0))
    (only macos (expect-appkit constraints 0 0))
    (only macos (expect-appkit insertRows 0 0))
    (only macos (expect-appkit removeRows 0 0))
    (only macos (expect-appkit moveRow 0 0))
    (only macos (expect-appkit reload 0 0))
    (only macos (expect-appkit stringValue 0 6))
    (only macos (expect-appkit ops 100 100))
    ; Swap two rows: a move, not a reload.
    (click (role button :name "Swap"))
    (only macos (expect-rows (css "list" :nth 0) 1000))
    (only macos (expect-appkit makeView 0 10))
    (only macos (expect-appkit insertRows 0 2))
    (only macos (expect-appkit removeRows 0 2))
    (only macos (expect-appkit moveRow 1 4))
    (only macos (expect-appkit reload 0 0))
    (only macos (expect-appkit ops 1 4))
    ; Remove one row.
    (click (role button :name "Remove"))
    (expect-visible (text "999 rows"))
    (only macos (expect-rows (css "list" :nth 0) 999))
    (only macos (expect-appkit makeView 0 10))
    (only macos (expect-appkit insertRows 0 0))
    (only macos (expect-appkit removeRows 1 1))
    (only macos (expect-appkit reload 0 0))
    (only macos (expect-appkit ops 1 3))
    ; Toggle the filter: 500 rows go in one batch, and come back in one.
    (click (role button :name "Odd"))
    (expect-visible (text "500 rows"))
    (only macos (expect-rows (css "list" :nth 0) 500))
    (only macos (expect-views (css "list" :nth 0) 1 40))
    (only macos (expect-appkit removeRows 0 0))
    (only macos (expect-appkit reload 1 1))
    (click (role button :name "Odd"))
    (expect-visible (text "999 rows"))
    (only macos (expect-rows (css "list" :nth 0) 999))
    (only macos (expect-views (css "list" :nth 0) 1 40))
    (only macos (expect-appkit insertRows 0 0))
    (only macos (expect-appkit reload 1 1))
    ; Clear: every row goes.
    (click (role button :name "Clear"))
    (expect-visible (text "0 rows"))
    (only macos (expect-rows (css "list" :nth 0) 0))
    (only macos (expect-appkit makeView 0 0))
    (only macos (expect-appkit reload 0 1))
    ; A lazy list of 100,000 rows: a table row for each place, views for the rows in sight only (C2, WN).
    (click (role button :name "Lazy 100,000"))
    (expect-visible (text "100000 lazy rows"))
    (only macos (expect-rows (css "list" :nth 1) 100000))
    (only macos (expect-views (css "list" :nth 1) 1 40))
    (only macos (expect-appkit makeView 1 40))
    (only macos (expect-appkit constraints 1 120))
    (only macos (expect-appkit reload 1 1))
    (only macos (expect-appkit handler 0 2))
    (only macos (expect-appkit ops 100 200))
    (expect-law)))
