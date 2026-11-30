; tests/parity/flip/flip_batch.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. FLIP of two keyed lists in one batch
; (docs/ANIMATION_DESIGN.md 8.6). The host keeps the old places of all marked items before the
; first op of the batch. `#mix` removes `#x1` from `#xlist` and reverses `#ylist` under it.
; The removal comes before the FLIP op of `#ylist`, so a host that keeps the places at that op
; gets the y deltas 20 px wrong (`#y2` does not move). Before: `#x1` 280, `#x2` 300, `#y1`
; 320, `#y2` 340, `#y3` 360 (20 px high, one under the other).
(test "Parity flip_batch"
  (setup
    (app "tests/parity/flip/flip_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 400)
    (expect-rect (css "#x1") 0 280 100 20)
    (expect-rect (css "#y1") 0 320 100 20)
    (expect-rect (css "#y3") 0 360 100 20)
    (click (css "#mix"))
    ; After: `#x2` 280, `#y3` 300, `#y2` 320, `#y1` 340. Each item starts at old - new.
    (expect-count (css "#x1") 0)
    (expect-css (css "#x2") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#y1") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#y2") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#y3") transform "matrix(1, 0, 0, 1, 0, 60)")
    (advance 100)
    (expect-css (css "#x2") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#y1") transform "matrix(1, 0, 0, 1, 0, -10)")
    (expect-css (css "#y2") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#y3") transform "matrix(1, 0, 0, 1, 0, 30)")
    (advance 100)
    (expect-css (css "#y3") transform "none")
    (expect-rect (css "#x2") 0 280 100 20)
    (expect-rect (css "#y3") 0 300 100 20)
    (expect-rect (css "#y2") 0 320 100 20)
    (expect-rect (css "#y1") 0 340 100 20)
    (expect-animating false)
    (expect-law)
    ; An insert above: `#unmix` puts `#x1` back first and gives `y1 y2 y3`. The new `#x1` does
    ; not move. After: `#x1` 280, `#x2` 300, `#y1` 320, `#y2` 340, `#y3` 360.
    (click (css "#unmix"))
    (expect-count (css "#x1") 1)
    (expect-css (css "#x1") transform "none")
    (expect-css (css "#x2") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#y1") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#y2") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#y3") transform "matrix(1, 0, 0, 1, 0, -60)")
    (advance 100)
    (expect-css (css "#y3") transform "matrix(1, 0, 0, 1, 0, -30)")
    (advance 100)
    (expect-css (css "#y3") transform "none")
    (expect-rect (css "#x1") 0 280 100 20)
    (expect-rect (css "#y1") 0 320 100 20)
    (expect-rect (css "#y3") 0 360 100 20)
    (expect-animating false)
    (expect-law)))
