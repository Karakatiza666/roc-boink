; Row EV4, docs/BOINK_SPECS.md 3.1 "Pointer steps": tests/spec/pointer_tpl, native runner only (the
; header of pointer.scm says what EV2 and EV3 turn on).
; The order of the handlers of one click (G2 to G6): a toggle's `input` and `change` handlers
; (each with its bind written first) run before the `click` handlers on its path, which see the
; committed value; a prevented click toggles nothing and its handlers run at once; a click on
; a label is one click, as its field's.
(test "values: the order of a toggle's change and click handlers"
  (setup
    (app "tests/spec/pointer_tpl/app.roc")
    (hosts native))
  (steps
    (click (css "#c1"))
    (expect-text (css "#l1") "hT cT")
    (click (css "#c1"))
    (expect-text (css "#l1") "hT cT hF cF")
    (click (css "#c2"))
    (expect-text (css "#l2") "h cT")
    (click (css "#r3 input" :nth 0))
    (expect-text (css "#l3") "h u")
    (expect-count (css "#r3 input") 1)
    (click (css "#c4"))
    (expect-text (css "#l4") "c")
    (expect-checked (css "#c4") false)
    (click (css "#size-s"))
    (expect-text (css "#l5") "c")
    (click (css "#size-m"))
    (expect-text (css "#l5") "c c")
    (click (css "#r7 label"))
    (expect-text (css "#l7") "c")
    (expect-checked (css "#c7") true)
    (expect-law)))
