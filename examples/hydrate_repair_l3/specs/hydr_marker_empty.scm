; RD1b (M9): an empty list is a marker pair with no rows; the close marker is its anchor, so a row
; the app adds goes in its place.
(test "hydration: an empty list"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (only web (host release-boot))
    (expect-hydrated)
    (expect-count (css "#empty li") 0)
    (click (css "#add-empty"))
    (click (css "#add-empty"))
    (expect-text (css "#empty") "e0e1")
    (expect-law)))
