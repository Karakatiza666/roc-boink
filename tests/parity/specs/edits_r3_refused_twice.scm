; JF1 (behavior text, rule R1 to R3): tests/blitz/edits/r3-refused-twice.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits r3-refused-twice"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#no"))
    (press "F8")
    (click (css "#r2"))
    (click (css "#r3"))
    (expect-checked (css "#r1") true)
    (expect-checked (css "#r2") false)
    (expect-checked (css "#r3") false)
    (expect-law)))
