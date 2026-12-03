(test "u5-other-field-writes-ends"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#a" "ab"))
    (only blitz (host type "#pair" "x"))
    (focus (css "#a"))
    (press "Control+z")
    (expect-value (css "#a") "PAIR")))
