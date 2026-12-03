(test "u14-answer-over-then-a-write-ends"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#up" "ab"))
    (press "F7")
    (press "Control+z")
    (expect-value (css "#up") "EXT")
    (press "Control+Shift+Z")
    (expect-value (css "#up") "EXT")))
