; RD1b (M2): whitespace and text nodes where the view has an element, at the start and middle of
; an element, at the end of a list and of #app, go; the elements are adopted.
(test "hydration: a foreign text node goes"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#hello") "hello")
    (mark-node (css "#name") "name")
    (only web (host page-script "foreignText"))
    (only web (host release-boot))
    (expect-same-node (css "#hello") "hello")
    (expect-same-node (css "#name") "name")
    (only web (host expect-repairs 4))
    (expect-law)))
