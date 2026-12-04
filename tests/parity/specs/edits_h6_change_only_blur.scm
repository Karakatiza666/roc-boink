; JF1 (behavior text, rule T6 and rule B (section 4)): tests/blitz/edits/h6-change-only-blur.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits h6-change-only-blur"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#late" "ax"))
    (focus (css "#no"))
    (expect-value (css "#late") "")
    (expect-focused (css "#no"))
    (expect-law)))
