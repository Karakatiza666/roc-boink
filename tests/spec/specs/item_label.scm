; The origin of an item write (docs/BOINK_SIGNALS.md 4.6, SE1): tests/spec/item_label_tpl.
; iltwokeys: a title write in an item of the first each. A second each over the same list
; with other keys (`id` and "z") shows the new title; a third with the same keys too.
; `expect-calls 5`: the each of the writer refreshes its own item only (1 call), the two
; sibling eaches all their items (2 + 2).
; `expect-law` checks that no hole changed outside the write set the template states.
(test "item labels: eaches over one list with other keys"
  (setup
    (app "tests/spec/item_label_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css ".b" :nth 0) "A")
    (click (css ".a" :nth 0))
    (expect-calls 5)
    (expect-text (css ".a" :nth 0) "Z")
    (expect-text (css ".b" :nth 0) "Z")
    (expect-text (css ".b" :nth 1) "B")
    (expect-text (css ".c" :nth 0) "Z")
    (expect-law)))
