(test "a3-refused-first"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "x"))
    (expect-value (css "#no") "")
    (only blitz (host expect selection "#no" 0 0))
    (expect-law)))
