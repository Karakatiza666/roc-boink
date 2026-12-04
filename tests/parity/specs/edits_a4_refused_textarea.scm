; JF1 (behavior text, rule T1 to T5): tests/blitz/edits/a4-refused-textarea.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits a4-refused-textarea"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#ta" "ab"))
    (press "Enter")
    (only web blitz (host type "#ta" "cx"))
    (only web blitz (host expect selection "#ta" 4 4))
    (expect-value (css "#ta") "ab\nc")
    (expect-text (css "#k") "ta=ab\\nc late= free= mute= b=00000 count=0 lw= slow=")
    (expect-law)))
