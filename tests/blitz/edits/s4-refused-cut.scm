(test "s4-refused-cut"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#fix"))
    (press "Home")
    (press "Shift+ArrowRight")
    (press "Control+x")
    (expect-value (css "#fix") "abc")
    (only blitz (host expect selection "#fix" 0 1))))
