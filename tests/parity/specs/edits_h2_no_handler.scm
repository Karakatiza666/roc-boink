; JF1 (behavior text, rule T6 and rule B (section 4)): tests/blitz/edits/h2-no-handler.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits h2-no-handler"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#mute" "ab"))
    (expect-value (css "#mute") "ab")
    (expect-text (css "#k") "ta= late= free= mute= b=00000 count=0 lw= slow=")))
