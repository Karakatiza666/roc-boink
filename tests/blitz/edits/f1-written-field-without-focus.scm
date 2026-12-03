(test "f1-written-field-without-focus"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#a" "q"))
    (only blitz (host type "#pair" "x"))
    (expect-value (css "#pair") "")
    (expect-value (css "#a") "PAIR")
    (expect-focused (css "#pair"))
    (expect-law)))
