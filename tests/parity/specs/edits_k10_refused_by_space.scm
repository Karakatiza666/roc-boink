; JF1 (behavior text, rule C1 to C6): tests/blitz/edits/k10-refused-by-space.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits k10-refused-by-space"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#no"))
    (press "F8")
    (focus (css "#b1"))
    (press "Space")
    (expect-checked (css "#b1") false)
    (expect-law)))
