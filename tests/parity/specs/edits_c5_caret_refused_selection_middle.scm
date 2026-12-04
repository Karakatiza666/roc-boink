; JF1 (behavior text, rule S1, S4, S5): tests/blitz/edits/c5-caret-refused-selection-middle.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits c5-caret-refused-selection-middle"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "abcd"))
    (press "Home")
    (press "Shift+ArrowRight")
    (press "Shift+ArrowRight")
    (only web blitz (host type "#no" "x"))
    (expect-value (css "#no") "abcd")
    (only web blitz (host expect selection "#no" 0 2))))
