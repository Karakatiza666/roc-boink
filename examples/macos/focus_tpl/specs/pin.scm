; M6, WN: the row of a lazy list that holds the focus stays mounted when a scroll takes it out
; of the range. The host gives the engine the row that holds the first responder (Lists.swift
; `focusMoved`: `boink_engine_lazy_pin`; the Linux test host's `moveFocus`), so the engine keeps
; that row, at its place, with the rows in sight. `expect-rows` is the table's `numberOfRows`,
; the whole list. The mounted rows differ between hosts (a layout adds an overscan), so the spec
; reads the rows by their text and the focus. The draft field is the first view that Tab
; reaches, so it has the focus at the start.
(test "focus: a focused row stays mounted"
  (setup
    (app "examples/macos/focus_tpl/app.roc" macos))
  (steps
    (expect-focused (label "Draft"))
    (only macos (expect-rows (css "list") 1000))
    (only macos (scroll (css "list") 0 17))
    (expect-visible (text "Item 3"))
    (focus (label "Note 3"))
    (expect-focused (label "Note 3"))
    (fill (label "Note 3") "kept")
    (only macos (scroll (css "list") 500 17))
    (expect-visible (text "Item 500"))
    (expect-absent (text "Item 4"))
    (expect-focused (label "Note 3"))
    (expect-value (label "Note 3") "kept")
    (only macos (expect-rows (css "list") 1000))
    (focus (label "Note 505"))
    (expect-focused (label "Note 505"))
    (expect-absent (label "Note 3"))
    (only macos (scroll (css "list") 0 17))
    (expect-focused (label "Note 505"))
    (blur (label "Note 505"))
    (expect-absent (label "Note 505"))
    (expect-value (label "Note 3") "kept")
    (only macos (expect-rows (css "list") 1000))
    (expect-law)))
