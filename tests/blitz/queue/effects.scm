; Converted from tests/blitz/queue/effects.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Blitz queue/effects"
  (setup
    (app "tests/blitz/queue/effects.roc")
    (hosts blitz))
  (steps
    (size 360 280)
    ; Desktop work queue Q2e and Q2h (docs/gpu/blitz-design.md 12), the pixel golden below:
    ; - opacity, clip paths and masks apply to all a box paints, its outline and outer box
    ; shadow included (CSS Color 4 `opacity`; CSS Masking 1: clipping and masking apply to
    ; the element's content, borders, outline and descendants, drawn on a temporary canvas;
    ; Blitz patch 0028): the faded card's black shadow and red outline are half strength,
    ; the clipped and the masked cards (white on white) show neither;
    ; - `overflow-x: clip` with `overflow-y: visible` clips horizontally only, and the other
    ; way round (CSS Overflow 3; 0030): the blue box overflows its grey box downwards on the
    ; left and sideways on the right.
    (only blitz (host expect pixels "tests/blitz/queue/goldens/effects.png"))
    (expect-law)))
