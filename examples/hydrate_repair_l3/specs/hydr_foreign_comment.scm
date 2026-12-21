; RD1b (M2): comments that are not region markers go, at the start, middle and end of an element
; and inside a list's row; the elements around them are adopted, and the list is the server's.
(test "hydration: a foreign comment goes"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#hello") "hello")
    (mark-node (css "#rows li" :nth 0) "row")
    (only web (host page-script "foreignComment"))
    (only web (host release-boot))
    (expect-same-node (css "#hello") "hello")
    (expect-same-node (css "#rows li" :nth 0) "row")
    (only web (host expect-repairs 4))
    (expect-law)))
