; JF1 (behavior text, rule T1 to T5): tests/blitz/edits/a9-refused-again.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits a9-refused-again"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "ab"))
    (only web blitz (host type "#no" "xx"))
    (expect-value (css "#no") "ab")
    (only web blitz (host type "#no" "c"))
    (expect-value (css "#no") "abc")
    (expect-law)))
