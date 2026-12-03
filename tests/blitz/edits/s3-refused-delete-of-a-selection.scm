(test "s3-refused-delete-of-a-selection"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#fix"))
    (press "Home")
    (press "Shift+ArrowRight")
    (press "Shift+ArrowRight")
    (press "Delete")
    (expect-value (css "#fix") "abc")
    (only blitz (host expect selection "#fix" 0 2))))
