(test "i1-refused-commit"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (ime preedit "x" 1))
    (only blitz (host expect selection "#no" 3 3))
    (only blitz (ime commit "x"))
    (expect-value (css "#no") "ab")
    (only blitz (host expect selection "#no" 2 2))
    (expect-law)))
