; JF1 (behavior text, rule B1): tests/blitz/edits/b1-details-refused.scm
; on the web and Blitz runners with one golden (Blitz has rule B since JF1d).
(test "edits b1-details-refused"
  (setup
    (app "tests/parity/edits/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (focus (css "#no"))
    (click (css "#sum"))
    (expect-no-attr (css "#det") "open")
    (expect-law)))
