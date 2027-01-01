; The drag reorder of a list (design 0010, mac-controls 3.16, step MC-S20): `reorder` lets the
; user drag rows. `host drag-row "#files" PLACE GAP` drags the row at PLACE and drops it before
; the row at GAP; when that row is selected the drag takes all selected rows. `onreorder` gets
; the places dragged and the gap, and the app moves its files with `Input.apply_reorder`. The
; status line "First" shows the first five names. File i is "Doc 00i" with (37 i mod 997) + 1
; KB and the kind Picture, Movie or Text by i mod 3.
(test "reorder"
  (setup
    (app "examples/macos/table/app.roc" macos))
  (steps
    (expect-visible (text "First Doc 001, Doc 002, Doc 003, Doc 004, Doc 005"))
    ; One row: the press selects it, and it goes before the fourth.
    (only macos (host drag-row "#files" 0 3))
    (expect-visible (text "First Doc 002, Doc 003, Doc 001, Doc 004, Doc 005"))
    (expect-visible (text "Picked Doc 001"))
    (expect-attr (role row :name "Doc 001 38 KB Picture") "selected" "true")
    ; Two rows: a Command click adds one to the selection, and a drag of either takes both,
    ; which stay in their order.
    (click (role row :name "Doc 002 75 KB Movie"))
    (click (role row :name "Doc 004 149 KB Picture") :mods "Primary")
    (expect-visible (text "Places 0, 3"))
    (only macos (host drag-row "#files" 3 5))
    (expect-visible (text "First Doc 003, Doc 001, Doc 005, Doc 002, Doc 004"))
    (expect-visible (text "Picked Doc 002, Doc 004"))
    (expect-attr (role row :name "Doc 004 149 KB Picture") "selected" "true")
    (expect-attr (role row :name "Doc 001 38 KB Picture") "selected" "false")
    ; A move from a sorted list keeps the order it shows, without the sort.
    (click (role columnheader :name "Size"))
    (expect-visible (text "Sorted by Size, ascending"))
    (expect-visible (text "First Doc 027, Doc 054, Doc 081, Doc 108, Doc 135"))
    (only macos (host drag-row "#files" 4 0))
    (expect-visible (text "Not sorted"))
    (expect-visible (text "First Doc 135, Doc 027, Doc 054, Doc 081, Doc 108"))))
