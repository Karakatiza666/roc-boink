(test "c1-caret-refused-end"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (host type "#no" "x"))
    (only blitz (host expect selection "#no" 2 2))))
