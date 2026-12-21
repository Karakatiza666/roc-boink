; RD1b (M9): a list of table rows: its markers are in the tbody, with the rows; an extra row goes.
(test "hydration: a list in a tbody"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#tab tbody") "tbody")
    (only web (host page-script "tbodyExtra"))
    (only web (host release-boot))
    (expect-count (css "#tab tr") 3)
    (expect-text (css "#tab") "abc")
    (expect-same-node (css "#tab tbody") "tbody")
    (only web (host expect-repairs 1))
    (expect-law)))
