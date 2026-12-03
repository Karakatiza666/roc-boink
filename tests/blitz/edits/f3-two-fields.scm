(test "f3-two-fields"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (host type "#late" "ax"))
    (focus (css "#no"))
    (only blitz (host type "#no" "x"))
    (expect-value (css "#late") "")
    (expect-value (css "#no") "ab")
    (expect-law)))
