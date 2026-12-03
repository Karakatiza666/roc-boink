(test "h3-wrapper-handler"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#wrap" "ab"))
    (only blitz (host type "#wrap" "x"))
    (expect-value (css "#wrap") "abx")
    (expect-law)))
