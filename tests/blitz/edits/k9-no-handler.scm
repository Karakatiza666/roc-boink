(test "k9-no-handler"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (click (css "#b6"))
    (expect-checked (css "#b6") true)
    (only blitz (host expect model-has "b6: False"))))
