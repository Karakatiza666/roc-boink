; JF1 (behavior text, rule T1 to T5): tests/blitz/edits/a2-refused-end.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits a2-refused-end"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "ab"))
    (only web blitz (host type "#no" "x"))
    (expect-value (css "#no") "ab")
    (expect-text (css "#m") "ab||||||||||")
    (expect-law)))
