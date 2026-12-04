; JF1 (behavior text, rule I1 to I5, S3): tests/blitz/edits/i9-write-while-composing-canceled-over-a-selection.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
; Cut: its Ctrl+Z tail is undo (section 7): the web leaves it to the browser.
(test "edits i9-write-while-composing-canceled-over-a-selection"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (only web blitz (host type "#no" "ab"))
    (press "Shift+ArrowLeft")
    (only web blitz (ime preedit "日" 3))
    (press "F2")
    (only web blitz (ime preedit "" 0))
    (expect-value (css "#no") "a")
    (only web blitz (host expect selection "#no" 1 1))))
