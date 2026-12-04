; JF1 (behavior text, rule T1 to T5): tests/blitz/edits/a1-accepted.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits a1-accepted"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "abc"))
    (expect-value (css "#no") "abc")
    (only web blitz (host expect selection "#no" 3 3))
    (press "ArrowLeft")
    (only web blitz (host type "#no" "y"))
    (expect-value (css "#no") "abyc")
    (only web blitz (host expect selection "#no" 3 3))
    (expect-text (css "#m") "abyc||||||||||")
    (expect-law)))
