(test "a5-refused-paste"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (host clipboard "PxQ"))
    (press "Control+v")
    (expect-value (css "#no") "ab")
    (expect-law)))
