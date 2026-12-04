; JF1 (behavior text, rule C1 to C6): tests/blitz/edits/k7-change-handler-around.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits k7-change-handler-around"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#no"))
    (press "F8")
    (click (css "#b4"))
    (expect-checked (css "#b4") true)
    (expect-law)))
