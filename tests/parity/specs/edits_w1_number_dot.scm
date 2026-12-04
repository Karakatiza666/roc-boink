; JF1 (behavior text, rule the known limits of rule B (section 4)): tests/blitz/edits/w1-number-dot.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits w1-number-dot"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#num" "1"))
    (expect-value (css "#num") "1")
    (only web blitz (host type "#num" "."))
    (expect-value (css "#num") "1")))
