; JF1 (behavior text, rule I1 to I5, S3): tests/blitz/edits/i4-write-while-composing-commit.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
; KE1: the write comes from #later's task, on the clock: `(seed 1)` puts the task's sleep on
; the Blitz task layer's simulation and the web's test clock, so it ends only at `advance`,
; after the preedit.
(test "edits i4-write-while-composing-commit"
  (setup
    (app "tests/parity/edits/app.roc")
    (seed 1)
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (click (css "#later")))
    (only web blitz (host type "#no" "ab"))
    (only web blitz (ime preedit "日" 3))
    (expect-text (css "#m") "ab||||||||||")
    (advance 600)
    (expect-text (css "#m") "EXT||||||||||")
    (only web (expect-value (css "#no") "ab日"))
    (only web blitz (host expect selection "#no" 3 3))
    (only web blitz (ime commit "日"))
    (expect-value (css "#no") "ab日")
    (expect-text (css "#m") "ab日||||||||||")
    (expect-law)))
