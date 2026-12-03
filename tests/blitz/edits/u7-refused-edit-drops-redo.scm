(test "u7-refused-edit-drops-redo"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (press "Control+z")
    (only blitz (host type "#no" "x"))
    (press "Control+Shift+Z")
    (expect-value (css "#no") "")))
