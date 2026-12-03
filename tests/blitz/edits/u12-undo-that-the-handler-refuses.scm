(test "u12-undo-that-the-handler-refuses"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#fix"))
    (press "Control+z")
    (expect-value (css "#fix") "abc")
    (only blitz (host type "#fix" "x"))
    (press "Control+z")
    (expect-value (css "#fix") "abc")
    (press "Control+Shift+Z")
    (expect-value (css "#fix") "abc")))
