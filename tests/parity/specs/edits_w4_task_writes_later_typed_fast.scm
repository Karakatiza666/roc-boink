; JF1 (behavior text, rule the known limits of rule B (section 4)): tests/blitz/edits/w4-task-writes-later-typed-fast.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits w4-task-writes-later-typed-fast"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#slow" "ab"))
    (until 1000 (expect-value (css "#slow") "b"))
    (only web (advance 400))
    (only blitz (wait 400))
    (expect-value (css "#slow") "b")))
