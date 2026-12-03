(test "w6-change-only-under-an-input-handler"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#lw" "ab"))
    (expect-value (css "#lw") "ab")))
