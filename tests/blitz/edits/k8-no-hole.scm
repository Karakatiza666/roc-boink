(test "k8-no-hole"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (click (css "#b5"))
    (expect-checked (css "#b5") true)))
