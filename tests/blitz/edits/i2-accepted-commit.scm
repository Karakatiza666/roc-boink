(test "i2-accepted-commit"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (ime preedit "日" 3))
    (only blitz (ime commit "日"))
    (expect-value (css "#no") "ab日")
    (expect-law)))
