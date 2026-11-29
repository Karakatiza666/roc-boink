; Converted from tests/desktop/m6/windows.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M6: several windows on Blitz documents, no OS
; windows (examples/desktop/ windows.roc; the intents of tests/dvui/window/windows.txt). Each
; window has its own document; a selector finds an element in any window and makes its window
; the current one (the keys go there).
(test "Desktop m6/windows"
  (setup
    (app "examples/desktop/windows.roc")
    (hosts desktop))
  (steps
    (only desktop (host expect windows 1))
    (expect-document-title "Windows")
    (click (css "#open_prefs"))
    (only desktop (host expect windows 2))
    (expect-document-title "Windows (prefs open)")
    (only desktop
      (host expect title "#prefs" "Preferences")
      (host expect winsize "#prefs" 300 200))
    (expect-count (css "#prefs_name") 1)
    ; The render law sees the window's document in place of the boink-window's content.
    (expect-law)
    (only desktop (host type "#prefs_name" "Ada"))
    (expect-text (css "#echo") "Ada")
    ; Ctrl+S in the child window runs the child's shortcut, not the main one's.
    (press "Control+s")
    (only desktop
      (host expect model-has "child_saves: 1")
      (host expect model-has "main_saves: 0"))
    (click (css "#open_prefs"))
    (press "Control+s")
    (only desktop
      (host expect model-has "main_saves: 1")
      (host expect model-has "child_saves: 1"))
    ; A size from the model resizes the window.
    (click (css "#prefs_wide"))
    (only desktop (host expect winsize "#prefs" 400 200))
    ; Focus into another window: Ctx.focus! finds the element there.
    (click (css "#edit_name"))
    (expect-focused (css "#prefs_name"))
    (click (css "#raise"))
    (expect-text (css "#raised") "raised: yes")
    ; The window manager's close of the child: its on_close unmounts it.
    (only desktop
      (host close "#prefs")
      (host expect windows 1)
      (host expect model-has "prefs_closes: 1"))
    (expect-count (css "#prefs_name") 0)
    ; Open it again, close it from inside (Done).
    (click (css "#open_prefs"))
    (only desktop (host expect windows 2))
    (click (css "#prefs_done"))
    (only desktop (host expect windows 1))
    ; A window without on_close: the window manager's close leaves it open.
    (click (css "#toggle_bare"))
    (only desktop (host expect windows 2))
    (expect-text (css "#bare_text") "No on_close: closing does nothing")
    (only desktop
      (host close "#bare")
      (host expect windows 2))
    (click (css "#toggle_bare"))
    (only desktop
      (host expect windows 1)
      ; The main window's close: on_close counts it, the window stays.
      (host close))
    (expect-text (css "#closes") "closes: 1")
    (only desktop (host expect windows 1))
    ; Quit unmounts the main window (a window ends the app here).
    (click (css "#quit"))
    (only desktop (host expect windows 0))))
