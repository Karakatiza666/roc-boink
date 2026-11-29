; Converted from tests/desktop/m3/tabbing.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: focus order on a real Blitz document
; (keys.roc): Tab and Shift+Tab move through the focusable elements in document order,
; skipping `tabindex=-1` and disabled ones; each focus is one `focus` event.
(test "Desktop m3/tabbing"
  (setup
    (app "tests/desktop/m3/keys.roc")
    (hosts desktop))
  (steps
    (click (css "#a"))
    (press "Tab")
    (expect-focused (css "#b"))
    (press "Tab")
    (expect-focused (css "#c"))
    (press "Tab")
    (expect-focused (css "#e"))
    (press "Shift+Tab")
    (expect-focused (css "#c"))
    (press "Shift+Tab")
    (expect-focused (css "#b"))
    (expect-text (css "#log") "focus a|focus b|focus c|focus e|focus c|focus b")
    (expect-law)))
