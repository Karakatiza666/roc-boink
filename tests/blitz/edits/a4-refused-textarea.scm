(test "a4-refused-textarea"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#ta" "ab"))
    (press "Enter")
    (only blitz (host type "#ta" "cx"))
    (only blitz (host expect selection "#ta" 4 4))
    (only blitz (host expect model-has "ta: \"ab"))
    (expect-law)))
