(test "w3-task-writes-later"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#slow" "a"))
    (expect-value (css "#slow") "")
    (wait 400)
    (expect-value (css "#slow") "a")))
