(test "u11-transformed-to-the-same-no-step"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#strip" "ab"))
    (only blitz (host type "#strip" "x"))
    (press "Control+z")
    (expect-value (css "#strip") "")))
