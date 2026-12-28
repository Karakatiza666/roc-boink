; Blitz patch 0075: an inline svg kept the color it was first drawn in.
(test "Blitz queue/svg_color"
  (setup
    (app "tests/blitz/queue/svg_color.roc")
    (hosts blitz))
  (steps
    (size 160 140)
    (only blitz (host expect pixels "tests/blitz/queue/goldens/svg_color.png" 32 1))
    (click (css "#class"))
    (click (css "#style"))
    (only blitz (host expect pixels "tests/blitz/queue/goldens/svg_color-changed.png" 32 1))
    (expect-law)))
