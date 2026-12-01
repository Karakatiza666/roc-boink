; Converted from tests/blitz/m3/hidpi.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: scale 2 on a real Blitz document
; (layout.roc), the DVUI windows-hidpi intent: every logical pixel is 2x2 physical pixels;
; rects stay logical (those of scale 1, but snapped to device pixels: a few half pixels where
; text sets a height, see layout-2x.rects against layout.rects), the painted image is twice
; the size; clicks find their elements.
(test "Blitz m3/hidpi"
  (setup
    (app "tests/blitz/m3/layout.roc")
    (hosts blitz))
  (steps
    (size 480 640 2)
    (only blitz
      (host expect rects "tests/blitz/m3/goldens/layout-2x.rects")
      (host expect pixels "tests/blitz/m3/goldens/layout-2x.png"))
    (click (css "#tab-b"))
    (expect-count (css "#pane-b") 1)
    (expect-law)))
