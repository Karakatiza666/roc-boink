; JF1 (behavior text, rule S1, S2): tests/blitz/edits/s4-refused-cut.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits s4-refused-cut"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#fix"))
    (press "Home")
    (press "Shift+ArrowRight")
    (press "Control+x")
    (expect-value (css "#fix") "abc")
    (only web blitz (host expect selection "#fix" 0 1))))
