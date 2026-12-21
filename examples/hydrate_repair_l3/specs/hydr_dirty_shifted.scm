; JF3 (J6), RD1b (M8): a row at the front of a list that the view does not have, and a field the
; user filled in a row: the list was repaired, so no field in it is kept or delivered (it would
; reach the wrong row): each field has the view's state, and the model is as it was.
(test "hydration: a filled field in a repaired list is not delivered"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#rows") "rows")
    (only web (host page-script "extraRow"))
    (fill (css "#rows input" :nth 2) "v")
    (blur (css "#rows input" :nth 2))
    (only web (host release-boot))
    (expect-same-node (css "#rows") "rows")
    (expect-text (css "#rows") "a=b=c=")
    (expect-value (css "#rows input" :nth 0) "")
    (expect-value (css "#rows input" :nth 1) "")
    (expect-value (css "#rows input" :nth 2) "")
    (expect-law)))
