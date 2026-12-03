(test "u4-write-from-elsewhere-ends"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (press "F2")
    (press "Control+z")
    (expect-value (css "#no") "EXT")
    (press "Control+Shift+Z")
    (expect-value (css "#no") "EXT")))
