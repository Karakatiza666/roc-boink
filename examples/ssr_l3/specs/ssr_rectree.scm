; H1 with a recursive snippet (RV10, docs/RENDER_VALUE_DESIGN.md 12): the server renders the tree
; of a recursive snippet (a Roc function with no state, its render a view value); the browser
; adopts those nodes, builds a new tree from the data after a write, and mounts it fresh after a
; client navigation away and back.
(test "ssr recursive snippet: server render, adoption, a new value, a fresh mount"
  (setup
    (page "/rectree")
    (hosts web))
  (steps
    (expect-status "/rectree" 200)
    (expect-body-has "/rectree" "<li class=\"dir\" data-depth=\"1\">sub<ul><li class=\"leaf\">b</li></ul></li>")
    (expect-body-lacks "/rectree" "boink:derive")
    (expect-adopted)
    (expect-document-title "Tree")
    (expect-count (css "#outline li") 4)
    (expect-text (css "#outline > li > ul > li.leaf") "a")
    (click (css "#grow"))
    (expect-count (css "#outline li") 5)
    (expect-text (css "#outline li[data-depth=\"2\"]") "subb")
    (click (css "#to-home"))
    (expect-current-location "/")
    (expect-count (css "#outline") 0)
    (back)
    (expect-current-location "/rectree")
    (expect-count (css "#outline li") 4)
    (expect-count (css "#outline li[data-depth=\"0\"]") 1)))
