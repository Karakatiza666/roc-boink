; Blitz patch 0072: an SVG background or mask image repeats. It was drawn once.
(test "Blitz queue/svg_tiles"
  (setup
    (app "tests/blitz/queue/svg_tiles.roc")
    (hosts blitz))
  (steps
    (size 160 460)
    (wait 100)
    (only blitz (host expect pixels "tests/blitz/queue/goldens/svg_tiles.png" 32 1))
    (expect-law)))
