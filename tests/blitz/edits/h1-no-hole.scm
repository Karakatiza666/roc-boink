(test "h1-no-hole"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#free" "ax"))
    (expect-value (css "#free") "ax")
    (only blitz (host expect model-has "free: \"a\""))))
