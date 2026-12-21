; H1 with a recursive snippet, check flavor (RV10): the page hydrates with no repair and the render
; law holds; a new value from the data. (After a write of `tree`, the key of the value keeps the
; old tree, and the law reports a model capture: a finding of RV10, not checked here.)
(test "ssr recursive snippet check: hydrated, no repair, the law"
  (setup
    (page "/rectree")
    (hosts web))
  (steps
    (expect-hydrated)
    (expect-law)
    (click (css "#grow"))
    (expect-count (css "#outline li") 5)
    (expect-text (css "#outline > li > ul > li > ul > li.leaf") "a")))
