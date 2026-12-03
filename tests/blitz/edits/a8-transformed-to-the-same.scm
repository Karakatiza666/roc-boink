(test "a8-transformed-to-the-same"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#strip" "ab"))
    (only blitz (host type "#strip" "x"))
    (expect-value (css "#strip") "ab")
    (expect-law)))
