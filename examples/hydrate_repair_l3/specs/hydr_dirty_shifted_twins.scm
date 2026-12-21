; JF3 (J6): as hydr_dirty_shifted, with rows of the same text, where a shift does not show: the
; extra row makes the list repaired, so the filled field is not delivered.
(test "hydration: a filled field in a repaired list of same-text rows is not delivered"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#twins") "twins")
    (only web (host page-script "extraTwin"))
    (fill (css "#twins input" :nth 1) "v")
    (blur (css "#twins input" :nth 1))
    (only web (host release-boot))
    (expect-same-node (css "#twins") "twins")
    (expect-count (css "#twins li") 2)
    (expect-text (css "#twins") "x=x=")
    (expect-value (css "#twins input" :nth 0) "")
    (expect-value (css "#twins input" :nth 1) "")
    (expect-law)))
