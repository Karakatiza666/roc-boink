(test "a9-refused-again"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (host type "#no" "xx"))
    (expect-value (css "#no") "ab")
    (only blitz (host type "#no" "c"))
    (expect-value (css "#no") "abc")
    (expect-law)))
