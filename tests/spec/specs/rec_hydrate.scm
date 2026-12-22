; H1 (docs/STATEFUL_RECURSION_DESIGN.md), server rendered: the browser adopts every server node of
; a chain 32 levels deep and of a wide tree of 5,000 nodes with no repair. A toggle at depth 30
; calls the one hole of that node (`expect-react`), and an add and a drop at depth 12 work.
(test "recursion: hydration, a toggle at depth 30 calls one hole, add and drop at depth 12"
  (setup
    (page "/rec_tree/?hold")
    (hosts web))
  (steps
    (only web (host release-boot))
    (expect-hydrated)
    (only web (host expect-repairs 0))
    (expect-count (css "#chain li") 32)
    (expect-count (css "#wide li") 5001)
    (expect-law)
    (click (css "#chain li[data-depth='30'] > button.t"))
    (expect-react "toggle30" :skip starts cancels ends running awaits settles)
    (expect-count (css "#chain li") 31)
    (click (css "#chain li[data-depth='30'] > button.t"))
    (expect-count (css "#chain li") 32)
    (click (css "#chain li[data-depth='12'] > button.add"))
    (expect-react "add12" :skip starts cancels ends running awaits settles)
    (expect-count (css "#chain li") 33)
    (click (css "#chain li[data-depth='12'] > button.drop"))
    (expect-react "drop12" :skip starts cancels ends running awaits settles)
    (expect-count (css "#chain li") 32)
    (expect-law)))
