(test "s8-refused-commit-over-a-selection"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#fix"))
    (press "Control+a")
    (only blitz (ime preedit "x" 1))
    (only blitz (ime commit "x"))
    (expect-value (css "#fix") "abc")
    (only blitz (host expect selection "#fix" 0 3))))
