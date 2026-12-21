; H1 with a recursive snippet, check flavor (RV10): the page hydrates with no repair and the render
; law holds; a new value from the data, and the law after the write of `tree` (the key and the view
; of the value hold the tree: allowed holders, docs/RENDER_VALUE_DESIGN.md D7).
(test "ssr recursive snippet check: hydrated, no repair, the law"
  (setup
    (page "/rectree")
    (hosts web))
  (steps
    (expect-hydrated)
    (expect-law)
    (click (css "#grow"))
    (expect-count (css "#outline li") 5)
    (expect-text (css "#outline > li > ul > li > ul > li.leaf") "a")
    (expect-law)))
