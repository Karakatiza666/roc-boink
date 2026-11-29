; Converted from tests/desktop/m7/quit-exit.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M7: the app-level quit of an app whose main
; window has no on_close ends it (as the window manager's close of the main window does;
; examples/desktop/counter.roc).
(test "Desktop m7/quit-exit"
  (setup
    (app "examples/desktop/counter.roc")
    (hosts desktop))
  (steps
    (click (css "#increment"))
    (expect-text (css "#count") "1")
    (only desktop (host quit))))
