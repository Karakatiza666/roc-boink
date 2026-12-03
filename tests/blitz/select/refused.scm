; DF1 and JF1d (docs/BOINK_CONSOLIDATE.md): on Blitz, a select shows the model's option after a
; choice that its own handler answered (rule B, as a text field): `#keep`'s `change` handler
; refuses every choice, so the select shows apple again, whether the choice came from its list or
; from a key; `#fix`'s handler writes cherry for any choice. A select with no handler (`#free`)
; and one whose handler is on the element around it (`#wrap`) keep the user's choice. The web
; half is row JF1 (4a); this spec assumes the same rule there.
(test "DF1 a refused select choice"
  (setup
    (app "tests/blitz/select/refused/app.roc")
    (hosts blitz))
  (steps
    (select-option (css "#keep") "b")
    (expect-text (css "#log") "keep b")
    (expect-value (css "#keep") "a")
    (expect-text (css "#keepm") "a")
    (press (css "#keep") "End")
    (expect-text (css "#log") "keep c")
    (expect-value (css "#keep") "a")
    (select-option (css "#fix") "banana")
    (expect-value (css "#fix") "c")
    (expect-text (css "#fixm") "c")
    (select-option (css "#free") "b")
    (expect-value (css "#free") "b")
    (select-option (css "#wrap") "b")
    (expect-text (css "#log") "wrap b")
    (expect-value (css "#wrap") "b")
    (expect-law)))
