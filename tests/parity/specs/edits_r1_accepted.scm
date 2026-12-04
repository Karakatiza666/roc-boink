; JF1 (behavior text, rule R1 to R3): tests/blitz/edits/r1-accepted.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits r1-accepted"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (click (css "#r2"))
    (expect-checked (css "#r1") false)
    (expect-checked (css "#r2") true)
    (expect-text (css "#n") "r2|0")
    (expect-law)))
