(test "u8-write-while-composing-ends"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (ime preedit "日" 3))
    (press "F2")
    (only blitz (ime preedit "" 0))
    (press "Control+z")
    (expect-value (css "#no") "EXT")))
