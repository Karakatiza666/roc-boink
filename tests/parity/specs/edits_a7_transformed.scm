; JF1 (behavior text, rule T1 to T5): tests/blitz/edits/a7-transformed.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits a7-transformed"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#up" "abc"))
    (expect-value (css "#up") "ABC")
    (press "ArrowLeft")
    (only web blitz (host type "#up" "x"))
    (expect-value (css "#up") "ABXC")
    (only web blitz (host expect selection "#up" 3 3))
    (expect-law)))
