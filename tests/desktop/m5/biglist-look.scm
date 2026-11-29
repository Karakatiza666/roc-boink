; Converted from tests/desktop/m5/biglist-look.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M5: the culled list scrolled by an odd number of
; rows (rect and pixel goldens): spacers, rows and stripes where a fully mounted list would
; put them.
(test "Desktop m5/biglist-look"
  (setup
    (app "examples/biglist/desktop.roc")
    (args "100000")
    (hosts desktop))
  (steps
    (wheel (css "#list") 3000)
    (wheel (css "#tw") 72)
    (only desktop
      (host expect rects "tests/desktop/m5/goldens/biglist-look.rects")
      (host expect pixels "tests/desktop/m5/goldens/biglist-look.png"))))
