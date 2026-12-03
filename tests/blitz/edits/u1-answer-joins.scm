(test "u1-answer-joins"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#up" "abc"))
    (press "Control+z")
    (expect-value (css "#up") "")
    (press "Control+Shift+Z")
    (expect-value (css "#up") "ABC")))
