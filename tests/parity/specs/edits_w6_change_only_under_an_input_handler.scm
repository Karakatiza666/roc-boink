; JF1 (behavior text, rule the known limits of rule B (section 4)): tests/blitz/edits/w6-change-only-under-an-input-handler.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits w6-change-only-under-an-input-handler"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#lw" "ab"))
    (expect-value (css "#lw") "ab")))
