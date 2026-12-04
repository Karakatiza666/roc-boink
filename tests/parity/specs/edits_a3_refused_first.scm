; JF1 (behavior text, rule T1 to T5): tests/blitz/edits/a3-refused-first.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits a3-refused-first"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "x"))
    (expect-value (css "#no") "")
    (only web blitz (host expect selection "#no" 0 0))
    (expect-law)))
