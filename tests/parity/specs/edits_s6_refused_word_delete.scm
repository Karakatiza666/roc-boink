; JF1 (behavior text, rule S1, S2): tests/blitz/edits/s6-refused-word-delete.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits s6-refused-word-delete"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#fix"))
    (press "Home")
    (press "Control+Delete")
    (expect-value (css "#fix") "abc")
    (only web blitz (host expect selection "#fix" 0 0))))
