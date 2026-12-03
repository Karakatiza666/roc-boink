(test "r2-refused"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#no"))
    (press "F8")
    (click (css "#r2"))
    (expect-checked (css "#r2") false)
    (expect-checked (css "#r1") true)
    (expect-checked (css "#r3") false)
    (expect-law)))
