; JF3 (J6), RD1b (M9): an await region whose part on the server is not the part of the view's
; first update (a page script puts the settled part in place of the pending one, as a server
; that had the result would), and a field after it that the user filled: the await region is
; repaired (one line) and its markers bound it, so the field after it is adopted, kept and
; delivered. The task then settles as in a page with no repair.
(test "hydration: an await settled on the server, pending in the view, with a changed field after it"
  (setup
    (page "/hydrate_await_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#after") "field")
    (only web (host page-script "awaitShift"))
    (fill (css "#after") "w")
    (blur (css "#after"))
    (only web (host release-boot))
    (only web (host expect-repairs 1))
    (only web (host expect-log "boink: hydration repaired rebuilt i at #app>0>0"))
    (expect-same-node (css "#after") "field")
    (expect-value (css "#after") "w")
    (expect-text (css "#log") "i:after")
    (expect-text (css "#settled") "done")
    (expect-absent (css "#pending"))
    (expect-adopted)
    (expect-law)))
