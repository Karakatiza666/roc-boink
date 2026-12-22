; H1 (docs/STATEFUL_RECURSION_DESIGN.md), check flavor: the browser keeps every server node of the
; 32 levels, and the render law holds after writes.
(test "ssr tree check: every server node kept, the law"
  (setup
    (page "/tree")
    (hosts web))
  (steps
    (expect-hydrated)
    (expect-law)
    (click (css "#tree li[data-depth='30'] > button"))
    (click (css "#tree li[data-depth='30'] > button"))
    (expect-count (css "#tree li") 32)
    (expect-law)))
