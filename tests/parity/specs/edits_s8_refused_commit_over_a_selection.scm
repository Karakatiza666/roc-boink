; JF1 (behavior text, rule S1, S2): tests/blitz/edits/s8-refused-commit-over-a-selection.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits s8-refused-commit-over-a-selection"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#fix"))
    (press "Control+a")
    (only web blitz (ime preedit "x" 1))
    (only web blitz (ime commit "x"))
    (expect-value (css "#fix") "abc")
    (only web blitz (host expect selection "#fix" 0 3))))
