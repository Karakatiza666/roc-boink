; CSS on the elements of an inline svg (docs/BOINK_CONSOLIDATE.md SV1, Blitz patch 0054).
(test "Blitz queue/svg_style"
  (setup
    (app "tests/blitz/queue/svg_style.roc")
    (hosts blitz))
  (steps
    (size 620 240)
    (only blitz
      ; A style hole sets its property only: the 20x20 square has no stroke (30x30 with one)
      ; and stays opaque. Before 0054 usvg read a second declaration in each of these values.
      (host expect ink "#hole-1" 360 440)
      (host expect ink "#hole-2" 360 440)
      (host expect ink "#hole-3" 360 440)
      (host expect ink "#hole-4" 360 440)
      (host expect ink "#hole-5" 360 440)
      (host expect ink "#hole-6" 360 440)
      ; The same text in a template's style attribute, and in an attribute that usvg takes for one.
      (host expect ink "#fixed-1" 360 440)
      (host expect ink "#fixed-2" 360 440)
      (host expect ink "#fixed-3" 360 440)
      (host expect ink "#fixed-4" 360 440)
      (host expect ink "#prefixed" 360 440))
    ; What styles draw: the fills, strokes, opacity, transform, gradient, currentColor, rule
    ; against style attribute, blend mode, markers, inherit and clip path of `good`. The golden
    ; is the one of the host without 0054.
    (click (css "#hide"))
    (only blitz (host expect pixels "tests/blitz/queue/goldens/svg_style.png" 2 0))
    ; An update of a style hole is drawn.
    (click (css "#flip"))
    (only blitz (host expect pixels "tests/blitz/queue/goldens/svg_style-flip.png" 2 0))
    (expect-law)))
