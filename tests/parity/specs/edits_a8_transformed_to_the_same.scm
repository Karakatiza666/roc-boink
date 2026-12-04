; JF1 (behavior text, rule T1 to T5): tests/blitz/edits/a8-transformed-to-the-same.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits a8-transformed-to-the-same"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#strip" "ab"))
    (only web blitz (host type "#strip" "x"))
    (expect-value (css "#strip") "ab")
    (expect-law)))
