; JF1 (behavior text, rule S1, S4, S5): tests/blitz/edits/c1-caret-refused-end.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits c1-caret-refused-end"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "ab"))
    (only web blitz (host type "#no" "x"))
    (only web blitz (host expect selection "#no" 2 2))))
