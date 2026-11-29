; Converted from tests/desktop/m3/overlays.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: overlays on a real Blitz document
; (layout.roc), the DVUI overlays intents: a menu (an absolute list over the content; a click
; on an item picks it and closes it), a modal dialog (fixed, over a backdrop: a click there
; hits the backdrop, not what is under it), Escape closes it (a document key subscription),
; tabs. Rect golden with the dialog open.
(test "Desktop m3/overlays"
  (setup
    (app "tests/desktop/m3/layout.roc")
    (hosts desktop))
  (steps
    (click (css "#menu-btn"))
    (expect-count (css "#menu") 1)
    (expect-visible (css "#item-Open"))
    (click (css "#item-Open"))
    (expect-count (css "#menu") 0)
    (expect-text (css "#status") "picked Open; scrolled no; resized 0; saves 0")
    (click (css "#open"))
    (expect-count (css "#dialog") 1)
    (only desktop (host expect rects "tests/desktop/m3/goldens/overlays-dialog.rects"))
    ; The backdrop covers the tab button: the click closes the dialog, the tab stays.
    (click (css "#backdrop"))
    (expect-count (css "#dialog") 0)
    (expect-attr (css "#tab-a") "class" "on")
    (click (css "#open"))
    (press "Escape")
    (expect-count (css "#dialog") 0)
    (click (css "#menu-btn"))
    (press "Escape")
    (expect-count (css "#menu") 0)
    (click (css "#tab-b"))
    (expect-attr (css "#tab-b") "class" "on")
    (expect-text (css "#pane-b") "The second tab, with more text in it.")
    (expect-law)))
