; JF1 (behavior text, rule the known limits of rule B (section 4)): tests/blitz/edits/w5-handler-writes-something-else.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits w5-handler-writes-something-else"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#count" "ab"))
    (expect-value (css "#count") "")))
