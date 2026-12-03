(test "h7-change-only-accepted"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#late" "ab"))
    (focus (css "#no"))
    (expect-value (css "#late") "ab")
    (only blitz (host expect model-has "late: \"ab\""))
    (expect-law)))
