(test "h5-change-only-enter"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#late" "ax"))
    (press "Enter")
    (expect-value (css "#late") "")
    (expect-law)))
