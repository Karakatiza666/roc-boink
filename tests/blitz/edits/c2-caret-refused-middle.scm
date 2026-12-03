(test "c2-caret-refused-middle"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (press "ArrowLeft")
    (only blitz (host type "#no" "x"))
    (expect-value (css "#no") "ab")
    (only blitz (host expect selection "#no" 1 1))
    (only blitz (host type "#no" "y"))
    (expect-value (css "#no") "ayb")
    (only blitz (host expect selection "#no" 2 2))))
