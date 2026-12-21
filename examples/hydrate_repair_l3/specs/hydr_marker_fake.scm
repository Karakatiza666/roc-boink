; RD1b (M9): a fake close marker that a page script puts in a list only makes a repair there,
; never script: the page ends as the view has it.
(test "hydration: a fake marker makes a repair only"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#twins") "twins")
    (only web (host page-script "fakeMarker"))
    (only web (host release-boot))
    (expect-text (css "#rows") "a=b=c=")
    (expect-same-node (css "#twins") "twins")
    (expect-law)))
