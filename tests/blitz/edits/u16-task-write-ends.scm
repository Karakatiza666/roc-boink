(test "u16-task-write-ends"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#slow" "a"))
    (wait 400)
    (press "Control+z")
    (expect-value (css "#slow") "a")))
