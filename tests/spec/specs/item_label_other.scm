; The origin of an item write (docs/BOINK_SIGNALS.md 4.6, SE1): tests/spec/item_label_tpl.
; ilother: an item handler of the first each writes `others`, which a sibling each shows:
; every item of that each shows the new value, not only the item with the writer's key.
; ilsel: a select write in the inner each of `others` writes `other.a` of its item
; (`select={other.a}`); the sibling each over `others` shows the new value in that item.
; `expect-law` checks that no hole changed outside the write set the template states.
(test "item labels: an item handler writes the list of a sibling each"
  (setup
    (app "tests/spec/item_label_tpl/app.roc")
    (hosts web))
  (steps
    (click (css ".o" :nth 0))
    (expect-text (css ".d" :nth 0) "Y")
    (expect-text (css ".d" :nth 1) "Y")
    (expect-law)
    (click (css ".s" :nth 0))
    (expect-text (css ".d" :nth 0) "S")
    (expect-text (css ".e" :nth 0) "S")
    (expect-text (css ".e" :nth 1) "Y")
    (expect-law)))
