; The file tree of examples/tree: a component that uses itself. State at any depth (select, add,
; rename, close and open, remove), and the render law holds.
(test "file tree: select, add, rename, close and open at any depth"
  (setup (app "examples/tree/app.roc") (hosts web))
  (steps
    (expect-count (css "li") 6)
    (click (css "li[data-id='6'] > button.select"))
    (expect-count (css "li.selected") 1)
    (expect-law)
    (click (css "li[data-id='5'] > button.add"))
    (expect-count (css "li") 7)
    (fill (css "li[data-id='6'] > input") "renamed")
    (click (css "li[data-id='2'] > button.toggle"))
    (expect-count (css "li") 3)
    (click (css "li[data-id='2'] > button.toggle"))
    (expect-value (css "li[data-id='6'] > input") "renamed")
    (click (css "li[data-id='5'] > button.remove"))
    (expect-count (css "li") 6)
    (expect-law)))
