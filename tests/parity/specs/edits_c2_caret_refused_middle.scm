; JF1 (behavior text, rule S1, S4, S5): tests/blitz/edits/c2-caret-refused-middle.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits c2-caret-refused-middle"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "ab"))
    (press "ArrowLeft")
    (only web blitz (host type "#no" "x"))
    (expect-value (css "#no") "ab")
    (only web blitz (host expect selection "#no" 1 1))
    (only web blitz (host type "#no" "y"))
    (expect-value (css "#no") "ayb")
    (only web blitz (host expect selection "#no" 2 2))))
