(test "s2-refused-backspace"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#fix"))
    (press "Home")
    (press "ArrowRight")
    (press "Backspace")
    (expect-value (css "#fix") "abc")
    (only blitz (host expect selection "#fix" 1 1))))
