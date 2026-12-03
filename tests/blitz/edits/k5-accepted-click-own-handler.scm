(test "k5-accepted-click-own-handler"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (click (css "#b2"))
    (expect-checked (css "#b2") true)
    (only blitz (host expect model-has "b2: True"))
    (expect-law)))
