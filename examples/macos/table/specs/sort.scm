; A table with columns (design 0010, mac-controls 3.14, step MC-S18): a click on a header sends
; `sort` to the list with the column and the direction; the app sorts the rows and sets `sort`,
; the arrow of the header. A second click on the same header flips the direction. A row of the
; table still selects (`onselect`). File i is "Doc 00i" with (37 i mod 997) + 1 KB, so the least
; is Doc 027 (3 KB), the most Doc 296 (983 KB). A lazy list mounts the first rows only (50 where
; there is no layout), so Doc 216 (the 8th by size) shows only when the rows are sorted, and
; Doc 001 (the 289th from the largest) goes.
(test "sort"
  (setup
    (app "examples/macos/table/app.roc" macos))
  (steps
    (expect-visible (text "Not sorted"))
    (expect-attr (role table :name "Files") "sort" "none")
    (expect-visible (text "Doc 001"))
    (only macos (expect-rows (role table :name "Files") 300))
    (click (role columnheader :name "Size"))
    (expect-visible (text "Sorted by Size, ascending"))
    (expect-attr (role table :name "Files") "sort" "asc:1")
    (expect-visible (text "Doc 027"))
    (expect-visible (text "3 KB"))
    (expect-visible (text "Doc 216"))
    (click (role columnheader :name "Size"))
    (expect-visible (text "Sorted by Size, descending"))
    (expect-attr (role table :name "Files") "sort" "desc:1")
    (expect-visible (text "983 KB"))
    (expect-absent (text "Doc 001"))
    (click (role row :name "Doc 296 983 KB Movie"))
    (expect-visible (text "Chosen Doc 296"))
    (click (role columnheader :name "Name"))
    (expect-visible (text "Sorted by Name, ascending"))
    (expect-attr (role table :name "Files") "sort" "asc:0")
    (expect-visible (text "Doc 001"))
    (only macos (expect-rows (role table :name "Files") 300))))
