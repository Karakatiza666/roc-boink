; Converted from tests/desktop/m3/shortcuts.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: shortcuts on a real Blitz document
; (keys.roc), the DVUI windows intent (Ctrl+S runs the app's shortcut): document key
; subscriptions get every keydown, wherever the focus is; one without `prevent` lets the key
; type, one with it (F2) keeps Blitz from handling the key.
(test "Desktop m3/shortcuts"
  (setup
    (app "tests/desktop/m3/keys.roc")
    (hosts desktop))
  (steps
    (press "Control+s")
    (expect-text (css "#saves") "saves 1, f2 0")
    (only desktop (host type "#a" "s"))
    (expect-value (css "#a") "s")
    (expect-text (css "#saves") "saves 1, f2 0")
    (press "Control+s")
    (expect-value (css "#a") "s")
    (expect-text (css "#saves") "saves 2, f2 0")
    (press "F2")
    (expect-text (css "#saves") "saves 2, f2 1")
    (expect-value (css "#a") "s")
    (expect-law)))
