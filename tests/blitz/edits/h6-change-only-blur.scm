(test "h6-change-only-blur"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#late" "ax"))
    (focus (css "#no"))
    (expect-value (css "#late") "")
    (expect-focused (css "#no"))
    (expect-law)))
