; JF1 (behavior text, rule S1, S2): tests/blitz/edits/s7-refused-delete-focused-end-of-selection-kept.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits s7-refused-delete-focused-end-of-selection-kept"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#fix"))
    (press "End")
    (press "Shift+ArrowLeft")
    (press "Delete")
    (expect-value (css "#fix") "abc")
    (only web blitz (host expect selection "#fix" 2 3))
    (press "Shift+ArrowLeft")
    (only web blitz (host expect selection "#fix" 1 3))))
