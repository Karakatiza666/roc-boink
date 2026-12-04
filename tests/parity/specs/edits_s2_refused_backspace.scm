; JF1 (behavior text, rule S1, S2): tests/blitz/edits/s2-refused-backspace.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits s2-refused-backspace"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#fix"))
    (press "Home")
    (press "ArrowRight")
    (press "Backspace")
    (expect-value (css "#fix") "abc")
    (only web blitz (host expect selection "#fix" 1 1))))
