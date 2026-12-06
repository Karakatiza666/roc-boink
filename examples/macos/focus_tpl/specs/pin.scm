; M6: the row of a windowed list that holds the focus stays mounted when a scroll takes it
; out of the window. The row sends `focusin` when a field in it gets the focus and `focusout`
; when the focus leaves it (Lists.swift `focusMoved`; the Linux test host's `moveFocus`), and
; the item's root `row` has the schema's `pin` (packages/macos/boink.zon `window`), so the
; engine keeps that row between the gaps, one row more than the window (the rows in sight
; and an overscan of 5: 22 rows after `scroll 0 17`, 26 after `scroll 500 17`).
; The first step scrolls to row 0 with 17 rows in sight, so the start is the same on the Swift
; host (which reports its window's rows) and on the Linux test host (which reports none).
; `expect-count (css "row")` counts the mounted rows; `expect-rows` is the table's
; `numberOfRows`, the whole list. The draft field is the first view that Tab reaches, so it
; has the focus at the start.
(test "focus: a focused row stays mounted"
  (setup
    (app "examples/macos/focus_tpl/app.roc" macos))
  (steps
    (expect-focused (label "Draft"))
    (only macos (expect-rows (css "list") 1000))
    (only macos (scroll (css "list") 0 17))
    (expect-count (css "row") 22)
    (focus (label "Note 3"))
    (expect-focused (label "Note 3"))
    (fill (label "Note 3") "kept")
    (only macos (scroll (css "list") 500 17))
    (expect-visible (text "Item 500"))
    (expect-absent (text "Item 4"))
    (expect-focused (label "Note 3"))
    (expect-value (label "Note 3") "kept")
    (expect-count (css "row") 27)
    (only macos (expect-rows (css "list") 1000))
    (focus (label "Note 505"))
    (expect-focused (label "Note 505"))
    (expect-absent (label "Note 3"))
    (expect-count (css "row") 26)
    (only macos (scroll (css "list") 0 17))
    (expect-focused (label "Note 505"))
    (expect-count (css "row") 23)
    (blur (label "Note 505"))
    (expect-absent (label "Note 505"))
    (expect-count (css "row") 22)
    (expect-value (label "Note 3") "kept")
    (only macos (expect-rows (css "list") 1000))
    (expect-law)))
