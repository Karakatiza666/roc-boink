; JF1 (behavior text, rule B1): a details whose own click handler accepts the toggle (the model's
; `open` flips) opens and closes once per click: the model's `open` is the answer, and the
; browser's own toggle after the click does not undo it. On the web and Blitz runners.
(test "edits b2-details-accepted"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (expect-no-attr (css "#det2") "open")
    (click (css "#sum2"))
    (expect-attr (css "#det2") "open" "")
    (expect-law)
    (click (css "#sum2"))
    (expect-no-attr (css "#det2") "open")
    (expect-law)))
