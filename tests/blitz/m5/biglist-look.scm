; Converted from tests/blitz/m5/biglist-look.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M5: the culled list scrolled by an odd number of
; rows (rect and pixel goldens): spacers, rows and stripes where a fully mounted list would
; put them.
(test "Blitz m5/biglist-look"
  (setup
    (app "examples/biglist_l3/blitz.roc")
    (args "100000")
    (hosts blitz))
  (steps
    (wheel (css "#list") 3000)
    (wheel (css "#tw") 72)
    (only blitz
      (host expect rects "tests/blitz/m5/goldens/biglist-look.rects")
      (host expect pixels "tests/blitz/m5/goldens/biglist-look.png"))))
