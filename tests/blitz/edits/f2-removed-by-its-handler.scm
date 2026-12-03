(test "f2-removed-by-its-handler"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#gone" "ab"))
    (only blitz (host type "#gone" "x"))
    (expect-text (css "#m") "||||||||ab||")
    (expect-law)))
