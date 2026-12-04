; JF1 (behavior text, rule T6 and rule B (section 4)): tests/blitz/edits/h7-change-only-accepted.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits h7-change-only-accepted"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#late" "ab"))
    (focus (css "#no"))
    (expect-value (css "#late") "ab")
    (expect-text (css "#k") "ta= late=ab free= mute= b=00000 count=0 lw= slow=")
    (expect-law)))
