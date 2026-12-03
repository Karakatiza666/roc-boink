(test "w1-number-dot"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#num" "1"))
    (expect-value (css "#num") "1")
    (only blitz (host type "#num" "."))
    (expect-value (css "#num") "1")))
