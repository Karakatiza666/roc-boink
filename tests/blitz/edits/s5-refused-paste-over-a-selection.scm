(test "s5-refused-paste-over-a-selection"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#fix"))
    (press "Home")
    (press "Shift+ArrowRight")
    (only blitz (host clipboard "PQ"))
    (press "Control+v")
    (expect-value (css "#fix") "abc")
    (only blitz (host expect selection "#fix" 0 1))))
