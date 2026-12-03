(test "c3-caret-refused-selection"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (press "Control+a")
    (only blitz (host type "#no" "x"))
    (expect-value (css "#no") "ab")
    (only blitz (host expect selection "#no" 0 2))))
