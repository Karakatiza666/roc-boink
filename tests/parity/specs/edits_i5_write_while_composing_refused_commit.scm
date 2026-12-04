; JF1 (behavior text, rule I1 to I5, S3): tests/blitz/edits/i5-write-while-composing-refused-commit.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits i5-write-while-composing-refused-commit"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "ab"))
    (only web blitz (ime preedit "x" 1))
    (press "F2")
    (only web blitz (host expect selection "#no" 3 3))
    (only web blitz (ime commit "x"))
    (expect-value (css "#no") "EXT")
    (expect-law)))
