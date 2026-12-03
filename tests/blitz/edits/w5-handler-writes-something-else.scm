(test "w5-handler-writes-something-else"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#count" "ab"))
    (expect-value (css "#count") "")))
