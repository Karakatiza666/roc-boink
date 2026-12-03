(test "c6-caret-transformed-shorter"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#strip" "ab"))
    (press "ArrowLeft")
    (only blitz (host clipboard "cxd"))
    (press "Control+v")
    (expect-value (css "#strip") "acdb")
    (only blitz (host expect selection "#strip" 3 3))))
