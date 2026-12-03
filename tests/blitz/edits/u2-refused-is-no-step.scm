(test "u2-refused-is-no-step"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (host type "#no" "x"))
    (press "Control+z")
    (expect-value (css "#no") "")
    (press "Control+z")
    (expect-value (css "#no") "")
    (press "Control+Shift+Z")
    (expect-value (css "#no") "ab")))
