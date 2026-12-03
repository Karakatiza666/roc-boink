(test "i7-write-of-the-same-text-while-composing"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "EXT"))
    (only blitz (ime preedit "日" 3))
    (press "F2")
    (only blitz (ime preedit "" 0))
    (expect-value (css "#no") "EXT")
    (expect-law)))
