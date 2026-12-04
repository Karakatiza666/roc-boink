; JF1 (behavior text, rule S1, S4, S5): tests/blitz/edits/c6-caret-transformed-shorter.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits c6-caret-transformed-shorter"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#strip" "ab"))
    (press "ArrowLeft")
    (only web blitz (host clipboard "cxd"))
    (press "Control+v")
    (expect-value (css "#strip") "acdb")
    (only web blitz (host expect selection "#strip" 3 3))))
