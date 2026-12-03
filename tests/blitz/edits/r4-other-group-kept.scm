(test "r4-other-group-kept"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (click (css "#s2"))
    (expect-checked (css "#s2") true)
    (expect-checked (css "#s1") false)
    (press "F8")
    (click (css "#r2"))
    (expect-checked (css "#r1") true)
    (expect-checked (css "#s2") true)
    (expect-checked (css "#s1") false)))
