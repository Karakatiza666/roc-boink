; JF1 (behavior text, rule C1 to C6): tests/blitz/edits/k8-no-hole.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits k8-no-hole"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (click (css "#b5"))
    (expect-checked (css "#b5") true)))
