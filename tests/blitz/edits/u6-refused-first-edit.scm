(test "u6-refused-first-edit"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "x"))
    (press "Control+z")
    (expect-value (css "#no") "")
    (press "Control+Shift+Z")
    (expect-value (css "#no") "")))
