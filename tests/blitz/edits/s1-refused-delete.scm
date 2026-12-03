(test "s1-refused-delete"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#fix"))
    (press "Home")
    (press "ArrowRight")
    (press "Delete")
    (expect-value (css "#fix") "abc")
    (only blitz (host expect selection "#fix" 1 1))))
