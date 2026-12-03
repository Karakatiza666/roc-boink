(test "i3-write-while-composing-canceled"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "ab"))
    (only blitz (ime preedit "日" 3))
    (press "F2")
    (only blitz (host expect selection "#no" 3 3))
    (only blitz (ime preedit "" 0))
    (expect-value (css "#no") "EXT")
    (expect-law)))
