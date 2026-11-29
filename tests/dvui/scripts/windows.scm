; Converted from tests/dvui/scripts/windows.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Windows, themes and fonts headless (batch 2B;
; tests/dvui/apps/windows.roc, 480x360). DVUI's testing backend has no OS windows: the child
; window is walked in place, and a user close is `fire SEL close ""` (the real window test
; closes OS windows, tests/dvui/window/windows.txt). Runs in DVUI's src/fonts directory (font
; paths). Regenerate the goldens with BOINK_GOLDEN_WRITE=1 (review the diff). The same script
; runs at BOINK_SCALE=2 (2x physical pixels): the rect goldens are in logical pixels and must
; not change.  Light (the scheme is unknown at start: `theme`, the light one, on DVUI's base
; theme).
(test "DVUI scripts/windows"
  (setup
    (app "tests/dvui/apps/windows.roc" dvui)
    (hosts dvui-walk))
  (steps
    (only dvui-walk
      (host expect themes 1)
      ; Alignment in a 300 px label, the mono and serif families, Hack's real bold and italic
      ; faces (from their own files), the state-shade and text roles as tokens.
      (host expect rects "tests/dvui/goldens/windows-main.rects")
      (host expect styles "tests/dvui/goldens/windows-light.styles"))
    ; The system turns dark: `theme_auto` picks the dark tokens; no Roc call (calls 0).
    (scheme dark)
    (only dvui-walk (host expect themes 2))
    (expect-calls 0)
    ; Restyled: the three aligned labels (surface_subtle), the muted echo label, the two
    ; role labels (theme fallbacks, such as the window fill, are not node facts).
    (only dvui-walk
      (host expect restyled 6)
      (host expect styles "tests/dvui/goldens/windows-dark.styles")
      (host expect rects "tests/dvui/goldens/windows-main.rects"))
    (scheme light)
    (only dvui-walk
      (host expect themes 3)
      (host expect styles "tests/dvui/goldens/windows-light.styles"))
    ; The child window: mounted by the model, walked in place here.
    (click (css "#open_prefs"))
    (expect-count (css "#prefs") 1)
    (expect-attr (css "#main") "title" "Windows (prefs open)")
    (fill (css "#prefs_name") "Ada")
    (expect-text (css "#echo") "Ada")
    ; A user close of the child: its on_close unmounts it.
    (only dvui-walk (host fire "#prefs" close ""))
    (expect-count (css "#prefs") 0)
    (only dvui-walk
      (host expect model "prefs_closes: 1")
      ; A user close of the main window: on_close counts it, the window stays.
      (host fire "#main" close ""))
    (expect-text (css "#closes") "closes: 1")
    (expect-count (css "#main") 1)
    ; Quit unmounts every window.
    (click (css "#quit"))
    (expect-count (css "window") 0)))
