; MA1, MAA2 (docs/ANIMATION_DESIGN.md 4.7): the rows of a windowed list fade by the table. A row has
; `in:row_fade|global` and `out:row_fade|global`. `expect-appkit insertAnimated` and `removeAnimated` count the table's
; row inserts and removals that animate (`.effectFade`); the Mac runner counts them, the Linux
; test host passes them.
; - Add: a model insert inside the window fades the new row in (1 animated insert). The row that
;   the window pushes out at the far edge is not a removal: it does not fade (0 animated removals).
; - Scroll: the window moves, rows mount and unmount, nothing fades (0 and 0), also back again.
; - Drop: a model removal inside the window fades the row out (1 animated removal). The row that
;   the window pulls in at the far edge does not fade in (0 animated inserts).
(test "fade-rows"
  (setup
    (app "examples/macos/fade_rows_tpl/app.roc" macos))
  (steps
    (expect-visible (text "1000 rows"))
    (only macos (expect-rows (css "list") 1000))
    (only macos (expect-views (css "list") 1 40))
    (click (role button :name "Add"))
    (expect-visible (text "1001 rows"))
    (expect-visible (text "Row 1000"))
    (only macos (expect-appkit insertAnimated 1 1))
    (only macos (expect-appkit removeAnimated 0 0))
    (only macos (expect-appkit insertFade 1 1))
    (only macos (expect-appkit insertRows 1 1))
    (only macos (expect-appkit removeRows 0 0))
    (only macos (expect-appkit reload 0 0))
    (only macos (expect-appkit rowsChanged 0 0))
    (only macos (expect-appkit fadeInMarked 1 1))
    (only macos (expect-appkit animatedChangeNone 0 0))
    (only macos (scroll (css "list") 500 20))
    (only macos (expect-appkit insertAnimated 0 0))
    (only macos (expect-appkit removeAnimated 0 0))
    (only macos (scroll (css "list") 0 20))
    (only macos (expect-appkit insertAnimated 0 0))
    (only macos (expect-appkit removeAnimated 0 0))
    (expect-visible (text "Row 1000"))
    (click (role button :name "Drop"))
    (expect-visible (text "1000 rows"))
    (expect-absent (text "Row 1000"))
    (only macos (expect-appkit removeAnimated 1 1))
    (only macos (expect-appkit removeFade 1 1))
    (only macos (expect-appkit insertAnimated 0 0))
    (only macos (expect-appkit removeRows 1 1))
    (only macos (expect-appkit insertRows 0 0))
    (only macos (expect-appkit reload 0 0))
    (only macos (expect-appkit animatedChangeNone 0 0))
    (expect-law)))
