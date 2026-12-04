; JF1 (behavior text, rule C1 to C6): tests/blitz/edits/k5-accepted-click-own-handler.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits k5-accepted-click-own-handler"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (click (css "#b2"))
    (expect-checked (css "#b2") true)
    (expect-text (css "#k") "ta= late= free= mute= b=01000 count=0 lw= slow=")
    (expect-law)))
