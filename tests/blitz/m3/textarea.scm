; Converted from tests/blitz/m3/textarea.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: a textarea on a real Blitz document
; (forms.roc): Enter is a new line, not a submit; `change` (patch 0002) when it loses the
; focus with another value; its placeholder paints while it is empty (patch 0004).
(test "Blitz m3/textarea"
  (setup
    (app "tests/blitz/m3/forms.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#notes" "one"))
    (press "Enter")
    (only blitz (host type "#notes" "two"))
    (expect-value (css "#notes") "one\ntwo")
    (only blitz (host expect model-has "notes: \"one"))
    (expect-text (css "#status") "")
    (click (css "#first"))
    (expect-text (css "#log") "notes change one\ntwo|focus true")
    (expect-focused (css "#first"))
    (expect-law)))
