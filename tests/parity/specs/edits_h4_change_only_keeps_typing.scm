; JF1 (behavior text, rule T6 and rule B (section 4)): tests/blitz/edits/h4-change-only-keeps-typing.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits h4-change-only-keeps-typing"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#late" "ax"))
    (expect-value (css "#late") "ax")))
