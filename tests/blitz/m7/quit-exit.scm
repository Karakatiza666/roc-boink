; Converted from tests/blitz/m7/quit-exit.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M7: the app-level quit of an app whose main
; window has no on_close ends it (as the window manager's close of the main window does;
; examples/blitz/counter_l3/counter.roc).
(test "Blitz m7/quit-exit"
  (setup
    (app "examples/blitz/counter_l3/counter.roc")
    (hosts blitz))
  (steps
    (click (css "#increment"))
    (expect-text (css "#count") "1")
    (only blitz (host quit))))
