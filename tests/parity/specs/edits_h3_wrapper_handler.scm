; JF1 (behavior text, rule T6 and rule B (section 4)): tests/blitz/edits/h3-wrapper-handler.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits h3-wrapper-handler"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#wrap" "ab"))
    (only web blitz (host type "#wrap" "x"))
    (expect-value (css "#wrap") "abx")
    (expect-law)))
