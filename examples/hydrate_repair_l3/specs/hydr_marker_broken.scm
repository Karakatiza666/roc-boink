; RD1b (M9), JF3 (J6): a page script removes the open marker of a list before the boot: that list
; is a full repair (its rows made again), never an error; a field the user filled in it is
; not delivered; the rest of the page is adopted.
(test "hydration: a broken marker makes its list a full repair"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#twins") "twins")
    (fill (css "#rows input" :nth 1) "v")
    (blur (css "#rows input" :nth 1))
    (only web (host page-script "brokenMarker"))
    (only web (host release-boot))
    (expect-text (css "#rows") "a=b=c=")
    (expect-value (css "#rows input" :nth 1) "")
    (expect-same-node (css "#twins") "twins")
    (expect-text (css "#log") "")
    (expect-law)
    (fill (css "#rows input" :nth 0) "w")
    (expect-text (css "#rows li" :nth 0) "a=w")))
