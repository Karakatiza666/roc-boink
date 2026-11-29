; Converted from tests/desktop/queue/fixed.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/fixed"
  (setup
    (app "tests/desktop/queue/shapes.roc")
    (hosts desktop))
  (steps
    (size 400 300)
    ; Desktop work queue Q1 (docs/gpu/blitz-design.md 12): fixed boxes hit and painted as in a
    ; browser (shapes.roc). The same markup behaves this way in Chromium.
    ;
    ; A modal layer: a fixed, z-indexed wrapper holding a fixed backdrop (z-index 10) and a
    ; fixed box (z-index 11). Both belong to the layer's stacking context (Blitz patch 0019;
    ; before it they were hoisted to the root's, under the layer, which took every click).
    (click (css "#open-layer"))
    (expect-count (css "#layer") 1)
    (expect-visible (css "#layer-ok"))
    (click (css "#layer-ok"))
    (expect-count (css "#layer") 0)
    (expect-text (css "#log") "layer ok")
    (click (css "#open-layer"))
    (only desktop (host pointer "#layer-backdrop" "0.95" "0.95"))
    (expect-count (css "#layer") 0)
    (expect-text (css "#log") "layer ok|layer backdrop")
    ; A dialog centred with `top: 50%; left: 50%; transform: translate(-50%, -50%)`: its rect is
    ; where it paints (patch 0021, getBoundingClientRect with transforms), so a click at the
    ; centre of its buttons hits them.
    (click (css "#open-centred"))
    (expect-rect (css "#centred") 78 97.5 244 105)
    (expect-visible (css "#centred-ok"))
    (click (css "#centred-ok"))
    (expect-count (css "#centred") 0)
    (click (css "#open-centred"))
    (click (css "#centred-cancel"))
    (expect-text (css "#log") "layer ok|layer backdrop|centred ok|centred cancel")
    (click (css "#open-centred"))
    (only desktop (host pointer "#centred-backdrop" "0.05" "0.95"))
    (expect-count (css "#centred") 0)
    (expect-text (css "#log") "layer ok|layer backdrop|centred ok|centred cancel|centred backdrop")
    ; A fixed, z-indexed bar over a document scrolled by 300 px stays at the top: painted there
    ; and hit there (patch 0020), its rect too (0021).
    (wheel (css "#tall") 300)
    (expect-scroll 0 300)
    (expect-rect (css "#bar") 0 0 400 32)
    (click (css "#bar-btn"))
    (expect-text (css "#log") "layer ok|layer backdrop|centred ok|centred cancel|centred backdrop|bar")
    (only desktop (host expect pixels "tests/desktop/queue/goldens/fixed-scrolled.png"))
    (expect-law)))
