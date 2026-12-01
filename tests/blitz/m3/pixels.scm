; Converted from tests/blitz/m3/pixels.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: a pixel golden of the layout app (layout.roc)
; on a real Blitz document, painted by vello_cpu with the bundled font; then with the menu
; open and a row hovered.
(test "Blitz m3/pixels"
  (setup
    (app "tests/blitz/m3/layout.roc")
    (hosts blitz))
  (steps
    (only blitz (host expect pixels "tests/blitz/m3/goldens/layout.png"))
    (click (css "#menu-btn"))
    (pointer-move (css "#hover"))
    (only blitz (host expect pixels "tests/blitz/m3/goldens/layout-menu.png"))
    (expect-law)))
