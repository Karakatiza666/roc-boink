(test "k1-accepted-change"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (click (css "#b1"))
    (expect-checked (css "#b1") true)
    (only blitz (host expect model-has "b1: True"))
    (click (css "#b1"))
    (expect-checked (css "#b1") false)
    (expect-law)))
