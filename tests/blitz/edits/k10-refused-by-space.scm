(test "k10-refused-by-space"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#no"))
    (press "F8")
    (focus (css "#b1"))
    (press "Space")
    (expect-checked (css "#b1") false)
    (expect-law)))
