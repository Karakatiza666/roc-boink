(test "s6-refused-word-delete"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#fix"))
    (press "Home")
    (press "Control+Delete")
    (expect-value (css "#fix") "abc")
    (only blitz (host expect selection "#fix" 0 0))))
