(test "b1-details-refused"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#no"))
    (click (css "#sum"))
    (expect-no-attr (css "#det") "open")
    (expect-law)))
