; JF1 (behavior text, rule C1 to C6): tests/blitz/edits/k1-accepted-change.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits k1-accepted-change"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (click (css "#b1"))
    (expect-checked (css "#b1") true)
    (expect-text (css "#k") "ta= late= free= mute= b=10000 count=0 lw= slow=")
    (click (css "#b1"))
    (expect-checked (css "#b1") false)
    (expect-law)))
