(test "c4-caret-refused-paste-middle"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (press "ArrowLeft")
    (only blitz (host clipboard "PxQ"))
    (press "Control+v")
    (expect-value (css "#no") "ab")
    (only blitz (host expect selection "#no" 1 1))))
