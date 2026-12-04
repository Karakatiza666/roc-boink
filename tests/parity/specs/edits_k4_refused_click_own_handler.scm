; JF1 (behavior text, rule C1 to C6): tests/blitz/edits/k4-refused-click-own-handler.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits k4-refused-click-own-handler"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#no"))
    (press "F8")
    (click (css "#b2"))
    (expect-checked (css "#b2") false)
    (expect-law)))
