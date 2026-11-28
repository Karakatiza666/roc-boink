; Step M17: the grid benchmark's scenario of docs/BOINK_MACOS_HANDOVER.md 3.3, one pass: the
; 100 by 100 grid (10,000 boxes in frames) mounts, then three hovers. C1: the mount makes
; the views of the cells (one per cell: a box holds no child) and activates two size
; constraints per box (its width and height, which the framed stack deactivates; no pins), and a
; hover makes none and activates no constraint; C5: the mount
; sends no HANDLER record per cell (the cells' handlers are the template's, a few records
; for 10,000 cells) and a hover writes one cell, not the grid. The Linux test host counts
; the records and passes the AppKit counters (see rows.scm). The times are printed by the
; Mac runner and recorded in tests/macos/bench.md, not judged. A hover is 9 hole and key
; calls whatever the grid's size (9 at 100 cells too), and a move between two cells is two turns.
(test "bench-grid"
  (setup
    (app "examples/macos/bench_grid_tpl/app.roc" macos))
  (steps
    (expect-visible (text "0 lines"))
    (click (role button :name "Build"))
    (expect-visible (text "100 lines"))
    (expect-count (css "hover") 10000)
    (only macos (expect-appkit makeView 10000 10200))
    (only macos (expect-appkit constraints 19000 21000))
    (only macos (expect-appkit stringValue 0 2))
    (only macos (expect-appkit handler 0 4))
    (only macos (expect-appkit ops 60000 60500))
    (pointer-move (css "hover" :nth 5050))
    (expect-calls 9)
    (only macos (expect-appkit makeView 0 0))
    (only macos (expect-appkit constraints 0 0))
    (only macos (expect-appkit stringValue 0 0))
    (only macos (expect-appkit handler 0 0))
    (only macos (expect-appkit ops 1 1))
    (pointer-move (css "hover" :nth 5051))
    (expect-calls 18)
    (only macos (expect-appkit makeView 0 0))
    (only macos (expect-appkit constraints 0 0))
    (only macos (expect-appkit ops 2 2))
    (pointer-move (css "hover" :nth 9999))
    (expect-calls 18)
    (only macos (expect-appkit makeView 0 0))
    (only macos (expect-appkit constraints 0 0))
    (only macos (expect-appkit ops 2 2))
    (expect-law)))
