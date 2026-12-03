(test "k6-click-handler-only-around"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (click (css "#b3"))
    (expect-checked (css "#b3") true)
    (only blitz (host expect model-has "b3: False"))
    (expect-text (css "#n") "r1|1")))
