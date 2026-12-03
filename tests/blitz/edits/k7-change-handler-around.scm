(test "k7-change-handler-around"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#no"))
    (press "F8")
    (click (css "#b4"))
    (expect-checked (css "#b4") true)
    (expect-law)))
