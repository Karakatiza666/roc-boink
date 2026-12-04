; JF1 (behavior text, rule F1 to F4): tests/blitz/edits/f1-written-field-without-focus.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits f1-written-field-without-focus"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#a" "q"))
    (only web blitz (host type "#pair" "x"))
    (expect-value (css "#pair") "")
    (expect-value (css "#a") "PAIR")
    (expect-focused (css "#pair"))
    (expect-law)))
