; Converted from tests/blitz/queue/clips.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Blitz queue/clips"
  (setup
    (app "tests/blitz/queue/clips.roc")
    (hosts blitz))
  (steps
    (size 400 300)
    ; Desktop work queue Q2b and Q2c (docs/gpu/blitz-design.md 12): a box is clipped, when
    ; painted and when hit, by the boxes on its containing-block chain that clip, not by those
    ; of the box that paints it (Blitz patches 0025, 0026), and an opacity group is not clipped
    ; to its border box (0027), as CSS specifies (Overflow 3, CSS 2.1 Appendix E, Color 4).
    ;
    ; An absolute box adopted by an opacity group, outside the group's box: hit, and painted
    ; with the group's opacity (the pixel golden below).
    (only blitz (host pointer "#escaped" "0.5" "0.5"))
    (expect-text (css "#log") "escaped")
    ; Boxes adopted by a small layer that clips: hit where the box that clips on their
    ; containing-block chain shows them (a static box that clips, a transformed box, a scroll
    ; container), not outside it; the layer's own clip does not apply.
    (only blitz
      (host pointer "#c-box" "0.3" "0.3")
      (host pointer "#c-box" "0.6" "0.6"))
    (expect-text (css "#log") "escaped|c-box")
    (only blitz
      (host pointer "#t-box" "0.3" "0.3")
      (host pointer "#t-box" "0.8" "0.8"))
    (expect-text (css "#log") "escaped|c-box|t-box")
    (wheel (css "#s-scroll") 40)
    (only blitz
      (host expect scroll "#s-scroll" 0 40)
      (host pointer "#s-box" "0.5" "0.1")
      (host pointer "#s-box" "0.5" "0.9"))
    (expect-text (css "#log") "escaped|c-box|t-box|s-box")
    ; A z-indexed box in a static box that clips: clipped by it (painted by the root's stacking
    ; context).
    (only blitz
      (host pointer "#z-box" "0.2" "0.2")
      (host pointer "#z-box" "0.6" "0.6"))
    (expect-text (css "#log") "escaped|c-box|t-box|s-box|z-box")
    ; An absolute box in a positioned box that clips: clipped by it.
    (only blitz
      (host pointer "#d-box" "0.1" "0.1")
      (host pointer "#d-box" "0.6" "0.6"))
    (expect-text (css "#log") "escaped|c-box|t-box|s-box|z-box|d-box")
    (only blitz (host expect pixels "tests/blitz/queue/goldens/clips.png"))
    ; A fixed backdrop in a small fixed layer that clips: it covers the viewport and is hit
    ; there.
    (click (css "#open-layer"))
    (expect-count (css "#layer") 1)
    (only blitz
      (host expect pixels "tests/blitz/queue/goldens/clips-layer.png")
      (host pointer "#layer-backdrop" "0.05" "0.95"))
    (expect-count (css "#layer") 0)
    (expect-text (css "#log") "escaped|c-box|t-box|s-box|z-box|d-box|backdrop")
    (expect-law)))
