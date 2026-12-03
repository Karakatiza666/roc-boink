(test "k3-refused-change-checked"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (click (css "#b1"))
    (press "F8")
    (click (css "#b1"))
    (expect-checked (css "#b1") true)
    (expect-law)))
