; JF1 (behavior text, rule I1 to I5, S3): tests/blitz/edits/i6-write-then-empty-preedit-then-commit.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits i6-write-then-empty-preedit-then-commit"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "ab"))
    (only web blitz (ime preedit "日" 3))
    (press "F2")
    (only web blitz (ime clear-commit "日"))
    (expect-value (css "#no") "ab日")))
