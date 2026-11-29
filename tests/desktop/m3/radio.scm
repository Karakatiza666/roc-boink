; Converted from tests/desktop/m3/radio.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: radio buttons on a real Blitz document
; (forms.roc). Blitz checks the radio on click and unchecks the others of its group; `change`
; (patch 0002) fires on the one that became checked, with "true", and not again for a click on
; the checked one. A click on a radio's label checks it (Blitz's label activation).
(test "Desktop m3/radio"
  (setup
    (app "tests/desktop/m3/forms.roc")
    (hosts desktop))
  (steps
    (click (css "#red"))
    (expect-checked (css "#red") true)
    (expect-checked (css "#green") false)
    (click (css "#blue"))
    (expect-checked (css "#red") false)
    (expect-checked (css "#blue") true)
    (click (css "#blue"))
    (click (css "#green-label"))
    (expect-checked (css "#green") true)
    (expect-checked (css "#blue") false)
    (expect-text (css "#color") "green")
    (expect-text (css "#log") "red true|blue true|green true")
    (expect-focused (css "#green"))
    (expect-law)))
