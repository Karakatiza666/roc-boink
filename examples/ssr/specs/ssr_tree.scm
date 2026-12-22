; H1 (docs/STATEFUL_RECURSION_DESIGN.md), both flavors: a component that uses itself, 32 levels
; deep, adopted from the server render. A toggle at depth 30 and back.
(test "ssr tree: a recursive component adopted, a toggle at depth 30"
  (setup
    (page "/tree")
    (hosts web))
  (steps
    (expect-adopted)
    (expect-document-title "Deep tree")
    (expect-count (css "#tree li") 32)
    (click (css "#tree li[data-depth='30'] > button"))
    (expect-count (css "#tree li") 31)
    (click (css "#tree li[data-depth='30'] > button"))
    (expect-count (css "#tree li") 32)))
