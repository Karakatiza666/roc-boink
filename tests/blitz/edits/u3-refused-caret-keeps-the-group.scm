(test "u3-refused-caret-keeps-the-group"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (host type "#no" "x"))
    (only blitz (host type "#no" "c"))
    (press "Control+z")
    (expect-value (css "#no") "")))
