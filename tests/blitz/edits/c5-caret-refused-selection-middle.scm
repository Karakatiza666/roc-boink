(test "c5-caret-refused-selection-middle"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "abcd"))
    (press "Home")
    (press "Shift+ArrowRight")
    (press "Shift+ArrowRight")
    (only blitz (host type "#no" "x"))
    (expect-value (css "#no") "abcd")
    (only blitz (host expect selection "#no" 0 2))))
