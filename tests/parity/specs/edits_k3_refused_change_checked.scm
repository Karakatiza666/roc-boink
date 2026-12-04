; JF1 (behavior text, rule C1 to C6): tests/blitz/edits/k3-refused-change-checked.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits k3-refused-change-checked"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (click (css "#b1"))
    (press "F8")
    (click (css "#b1"))
    (expect-checked (css "#b1") true)
    (expect-law)))
