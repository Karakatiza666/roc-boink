(test "u10-change-answer-joins"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#late" "ab"))
    (only blitz (host type "#late" "x"))
    (press "Enter")
    (expect-value (css "#late") "")
    (press "Control+z")
    (expect-value (css "#late") "")))
