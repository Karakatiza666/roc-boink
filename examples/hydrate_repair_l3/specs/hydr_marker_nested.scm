; RD1b (M9): lists in the rows of a list. In #nest each row is an element with a list in it; in
; #flat each row is a list, so the markers of the rows are siblings of the list's, paired as a
; stack. A row the first inner list does not have goes; every other row is adopted.
(test "hydration: nested lists"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#nest > li" :nth 1) "g2")
    (mark-node (css "#flat b" :nth 2) "t3")
    (only web (host page-script "nestedExtra"))
    (only web (host page-script "flatExtra"))
    (only web (host release-boot))
    (expect-text (css "#nest") "g1t1t2g2t3")
    (expect-same-node (css "#nest > li" :nth 1) "g2")
    (expect-text (css "#flat") "t1t2t3")
    (expect-same-node (css "#flat b" :nth 2) "t3")
    (only web (host expect-repairs 2))
    (expect-law)))
