(test "r1-accepted"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (click (css "#r2"))
    (expect-checked (css "#r1") false)
    (expect-checked (css "#r2") true)
    (only blitz (host expect model-has "pick: \"r2\""))
    (expect-law)))
