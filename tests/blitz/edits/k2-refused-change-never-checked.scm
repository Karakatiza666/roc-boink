(test "k2-refused-change-never-checked"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#no"))
    (press "F8")
    (click (css "#b1"))
    (expect-checked (css "#b1") false)
    (expect-law)))
