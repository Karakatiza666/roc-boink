; JF1 (behavior text, rule I1 to I5, S3): tests/blitz/edits/i7-write-of-the-same-text-while-composing.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
; KE1: the write comes from #later_same's task, on the clock: `(seed 1)` puts the task's sleep
; on the Blitz task layer's simulation and the web's test clock, so it ends only at `advance`,
; after the preedit. The task writes the text the field has and counts in #k: the count shows
; that the write arrived while the preedit was up. A same-text write sends no value op, so no
; host compares it: the web's served mutant writes the model's value into a composing field at
; each update. Blitz writes a field only at a value op (its equality check, `keep_editor`, is
; there), so it has no matching host mutant.
(test "edits i7-write-of-the-same-text-while-composing"
  (setup
    (app "tests/parity/edits/app.roc")
    (seed 1)
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (click (css "#later_same")))
    (only web blitz (host type "#no" "EXT"))
    (only web blitz (ime preedit "日" 3))
    (expect-text (css "#k") "ta= late= free= mute= b=00000 count=0 lw= slow=")
    (advance 600)
    (expect-text (css "#k") "ta= late= free= mute= b=00000 count=1 lw= slow=")
    (only web (expect-value (css "#no") "EXT日"))
    (only web blitz (ime preedit "" 0))
    (expect-value (css "#no") "EXT")
    (expect-law)))
