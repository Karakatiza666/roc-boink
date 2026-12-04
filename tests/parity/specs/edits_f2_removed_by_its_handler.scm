; JF1 (behavior text, rule F1 to F4): tests/blitz/edits/f2-removed-by-its-handler.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits f2-removed-by-its-handler"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#gone" "ab"))
    (only web blitz (host type "#gone" "x"))
    (expect-text (css "#m") "||||||||ab||")
    (expect-law)))
