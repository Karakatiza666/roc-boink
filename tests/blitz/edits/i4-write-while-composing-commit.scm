(test "i4-write-while-composing-commit"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (ime preedit "日" 3))
    (press "F2")
    (only blitz (host expect selection "#no" 3 3))
    (only blitz (ime commit "日"))
    (expect-value (css "#no") "ab日")
    (only blitz (host expect model-has "no: \"ab日\""))
    (expect-law)))
