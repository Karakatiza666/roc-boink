; examples/promises_l3/app.roc (keys.scm says more): an item label (`items[]`, docs/BOINK_WRITES.md
; 3.7) on a handler that adds an item. The each keeps its items, so the new one is not in the
; live DOM: the render law breaks too (`expect-law-fail`), and the `expect-law` after it reads
; only the debug check's lines. A root handler that fixes the list tells nothing.
(test "promises: an item label on a handler that adds an item"
  (setup
    (app "examples/promises_l3/app.roc")
    (hosts web))
  (steps
    (click (css "#items"))
    (expect-promise "broken promise: item label: the \"click\" handler, whose labels keep the lists of their items (items[]), changed one: the item count of an each changed from \"2\" to \"3\"")
    (expect-law-fail "render <li>q2</li>, live DOM ")
    (click (css "#reset"))
    (expect-law)))
