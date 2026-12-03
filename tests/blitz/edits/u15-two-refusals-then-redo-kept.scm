(test "u15-two-refusals-then-redo-kept"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (press "ArrowLeft")
    (only blitz (host type "#no" "c"))
    (press "Control+z")
    (expect-value (css "#no") "ab")
    (press "Control+Shift+Z")
    (expect-value (css "#no") "acb")
    (press "Control+z")
    (press "Control+z")
    (expect-value (css "#no") "")))
