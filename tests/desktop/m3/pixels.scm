; Converted from tests/desktop/m3/pixels.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: a pixel golden of the layout app (layout.roc)
; on a real Blitz document, painted by vello_cpu with the bundled font; then with the menu
; open and a row hovered.
(test "Desktop m3/pixels"
  (setup
    (app "tests/desktop/m3/layout.roc")
    (hosts desktop))
  (steps
    (only desktop (host expect pixels "tests/desktop/m3/goldens/layout.png"))
    (click (css "#menu-btn"))
    (pointer-move (css "#hover"))
    (only desktop (host expect pixels "tests/desktop/m3/goldens/layout-menu.png"))
    (expect-law)))
