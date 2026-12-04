; JF1, rule I1 and I4 of the behavior text: while a field composes, its `input` handler does not
; run (nothing is delivered or written); the commit is delivered once. `#count`'s own `input`
; handler counts its calls and its value hole is always "": two preedits, then a commit, are
; one call, and the field then shows the model's "" (rule B: the commit is answered).
(test "edits i10-delivered-once"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#count"))
    (only web blitz (ime preedit "k" 1))
    (only web blitz (ime preedit "ka" 2))
    (expect-text (css "#k") "ta= late= free= mute= b=00000 count=0 lw= slow=")
    (only web blitz (ime commit "か"))
    (expect-text (css "#k") "ta= late= free= mute= b=00000 count=1 lw= slow=")
    (expect-value (css "#count") "")
    (expect-law)))
