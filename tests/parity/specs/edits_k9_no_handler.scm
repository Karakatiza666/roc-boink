; JF1 (behavior text, rule C1 to C6): tests/blitz/edits/k9-no-handler.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits k9-no-handler"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (click (css "#b6"))
    (expect-checked (css "#b6") true)
    (expect-text (css "#k") "ta= late= free= mute= b=00000 count=0 lw= slow=")))
