; Converted from tests/desktop/queue/body.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/body"
  (setup
    (app "tests/desktop/queue/body.roc")
    (hosts desktop))
  (steps
    (size 300 300)
    ; Desktop work queue Q2f (docs/gpu/blitz-design.md 12): the body's `overflow: hidden` is
    ; applied to the viewport and the body's used `overflow` is `visible` (CSS Overflow 3,
    ; "overflow viewport propagation"; Blitz patch 0029). The 100 px high body clips neither
    ; its tall box nor its z-indexed box (both hit and painted below 100 px), and the
    ; viewport, `hidden`, does not scroll by wheel though the document is taller (a guard
    ; here: without the patch the body's own `hidden` stops the wheel too; the Blitz test
    ; `overflow_propagation` wheels outside the body).
    (only desktop
      (host pointer "#tall" "0.5" "0.8")
      (host pointer "#z" "0.5" "0.8"))
    (expect-text (css "#log") "tall|z")
    (only desktop (host expect pixels "tests/desktop/queue/goldens/body.png"))
    (wheel (css "#log") 200)
    (expect-scroll 0 0)
    (expect-law)))
