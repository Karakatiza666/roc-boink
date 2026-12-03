(test "a2-refused-end"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (host type "#no" "x"))
    (expect-value (css "#no") "ab")
    (expect-text (css "#m") "ab||||||||||")
    (expect-law)))
