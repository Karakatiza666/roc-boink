(test "w2-number-minus"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#num"))
    (press "Control+a")
    (only blitz (host type "#num" "-"))
    (expect-value (css "#num") "0")))
