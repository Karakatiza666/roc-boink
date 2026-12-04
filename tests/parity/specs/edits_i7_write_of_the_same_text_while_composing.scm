; JF1 (behavior text, rule I1 to I5, S3): tests/blitz/edits/i7-write-of-the-same-text-while-composing.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits i7-write-of-the-same-text-while-composing"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "EXT"))
    (only web blitz (ime preedit "日" 3))
    (press "F2")
    (only web blitz (ime preedit "" 0))
    (expect-value (css "#no") "EXT")
    (expect-law)))
