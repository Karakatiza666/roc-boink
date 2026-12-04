; JF1 (behavior text, rule T6 and rule B (section 4)): tests/blitz/edits/h1-no-hole.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits h1-no-hole"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#free" "ax"))
    (expect-value (css "#free") "ax")
    (expect-text (css "#k") "ta= late= free=a mute= b=00000 count=0 lw= slow=")))
