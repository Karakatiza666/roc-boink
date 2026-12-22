; A component that uses itself (docs/STATEFUL_RECURSION_DESIGN.md H1 and H3) with no server
; render: a chain 32 levels deep and a wide tree of 5,000 nodes mount, a toggle deep in the chain
; and an add and a drop at depth 12 change that node only, and the render law holds.
(test "recursion: a deep chain and a wide tree, toggle, add and drop"
  (setup
    (app "tests/spec/rec_tree/app.roc")
    (hosts web blitz))
  (steps
    (expect-count (css "#chain li") 32)
    (expect-count (css "#wide li") 5001)
    (expect-count (css "#cap li") 0)
    (expect-law)
    (click (css "#chain li[data-depth='30'] > button.t"))
    (expect-count (css "#chain li") 31)
    (click (css "#chain li[data-depth='30'] > button.t"))
    (expect-count (css "#chain li") 32)
    (click (css "#chain li[data-depth='12'] > button.add"))
    (expect-count (css "#chain li") 33)
    (click (css "#chain li[data-depth='12'] > button.drop"))
    (expect-count (css "#chain li") 32)
    (expect-count (css "#wide li") 5001)
    (expect-law)))
