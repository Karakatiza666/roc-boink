; JF1 (behavior text, rule I1 to I5, S3): tests/blitz/edits/i9-write-while-composing-canceled-over-a-selection.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
; Cut: its Ctrl+Z tail is undo (section 7): the web leaves it to the browser.
; KE1: the write comes from #later's task, on the clock: `(seed 1)` puts the task's sleep on
; the Blitz task layer's simulation and the web's test clock, so it ends only at `advance`,
; after the preedit.
(test "edits i9-write-while-composing-canceled-over-a-selection"
  (setup
    (app "tests/parity/edits/app.roc")
    (seed 1)
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (click (css "#later")))
    (only web blitz (host type "#no" "ab"))
    (press "Shift+ArrowLeft")
    (only web blitz (ime preedit "日" 3))
    (expect-text (css "#m") "ab||||||||||")
    (advance 600)
    (expect-text (css "#m") "EXT||||||||||")
    (only web blitz (ime preedit "" 0))
    (expect-value (css "#no") "a")
    (only web blitz (host expect selection "#no" 1 1))))
