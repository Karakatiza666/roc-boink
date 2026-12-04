; JF1 (behavior text, rule T6 and rule B (section 4)): tests/blitz/edits/h5-change-only-enter.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits h5-change-only-enter"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#late" "ax"))
    (press "Enter")
    (expect-value (css "#late") "")
    (expect-law)))
