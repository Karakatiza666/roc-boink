(test "w4-task-writes-later-typed-fast"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#slow" "ab"))
    (wait 400)
    (expect-value (css "#slow") "b")))
