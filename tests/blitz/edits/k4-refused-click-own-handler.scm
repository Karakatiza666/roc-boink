(test "k4-refused-click-own-handler"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#no"))
    (press "F8")
    (click (css "#b2"))
    (expect-checked (css "#b2") false)
    (expect-law)))
