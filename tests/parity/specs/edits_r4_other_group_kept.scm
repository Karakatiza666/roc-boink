; JF1 (behavior text, rule R1 to R3): tests/blitz/edits/r4-other-group-kept.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits r4-other-group-kept"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (click (css "#s2"))
    (expect-checked (css "#s2") true)
    (expect-checked (css "#s1") false)
    (press "F8")
    (click (css "#r2"))
    (expect-checked (css "#r1") true)
    (expect-checked (css "#s2") true)
    (expect-checked (css "#s1") false)))
