; JF3 (J6), RD1b (M9): a `show` region that the server has and the view has not (a page script puts
; its part between the markers), and a field after it that the user filled: the region is
; repaired and the markers bound it, so the field after it is adopted, kept and delivered.
(test "hydration: a show the view has not, with a changed field after it"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (only web (host page-script "showShift"))
    (fill (css "#after") "w")
    (blur (css "#after"))
    (only web (host release-boot))
    (expect-absent (css "#ghost"))
    (expect-value (css "#after") "w")
    (expect-text (css "#log") "i:after")
    (only web (host expect-repairs 1))
    (expect-law)))
