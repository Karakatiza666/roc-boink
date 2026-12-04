; JF1 (behavior text, rule F1 to F4): tests/blitz/edits/f3-two-fields.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits f3-two-fields"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "ab"))
    (only web blitz (host type "#late" "ax"))
    (focus (css "#no"))
    (only web blitz (host type "#no" "x"))
    (expect-value (css "#late") "")
    (expect-value (css "#no") "ab")
    (expect-law)))
