(test "h4-change-only-keeps-typing"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#late" "ax"))
    (expect-value (css "#late") "ax")))
