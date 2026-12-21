; RD1b (M4): a row that the server lacks is created in its place; the other rows are adopted.
(test "hydration: a missing row is created"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#rows li" :nth 0) "first")
    (only web (host page-script "missingRow"))
    (only web (host release-boot))
    (expect-text (css "#rows") "a=b=c=")
    (expect-same-node (css "#rows li" :nth 0) "first")
    (only web (host expect-repairs 1))
    (expect-law)
    (fill (css "#rows input" :nth 2) "v")
    (expect-text (css "#rows li" :nth 2) "c=v")))
