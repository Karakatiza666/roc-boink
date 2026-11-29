; Converted from tests/desktop/m7/quit.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M7: the app-level quit (Cmd+Q, the Dock's Quit
; and logout on macOS; quit.rs) is the main window's close, whichever window is current: the
; main window's on_close runs (it counts here) and every window stays
; (examples/desktop/windows.roc).
(test "Desktop m7/quit"
  (setup
    (app "examples/desktop/windows.roc")
    (hosts desktop))
  (steps
    (only desktop (host expect windows 1))
    (click (css "#open_prefs"))
    (only desktop
      (host expect windows 2)
      ; The keys go to the preferences window now; the quit still goes to the main one.
      (host type "#prefs_name" "Ada")
      (host quit))
    (expect-text (css "#closes") "closes: 1")
    (only desktop
      (host expect model-has "prefs_closes: 0")
      (host expect windows 2)
      (host quit))
    (expect-text (css "#closes") "closes: 2")))
