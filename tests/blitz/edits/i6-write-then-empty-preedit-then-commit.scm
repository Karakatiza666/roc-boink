(test "i6-write-then-empty-preedit-then-commit"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (ime preedit "日" 3))
    (press "F2")
    (only blitz (ime clear-commit "日"))
    (expect-value (css "#no") "ab日")))
