; JF1 (behavior text, rule S1, S4, S5): tests/blitz/edits/c3-caret-refused-selection.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits c3-caret-refused-selection"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "ab"))
    (press "Control+a")
    (only web blitz (host type "#no" "x"))
    (expect-value (css "#no") "ab")
    (only web blitz (host expect selection "#no" 0 2))))
