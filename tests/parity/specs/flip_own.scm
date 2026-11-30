; tests/parity/flip/flip_own.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. Step E4 (docs/ANIMATION_ENGINES.md 12.3): a FLIP of
; items with their own transform. `#o1` (y 200 px) and `#o2` (220 px) have `transform:
; translateX(5px)` and `Anim.flip` (200 ms, linear). The FLIP's translate is added to the own
; transform (`composite: add` on the web, `animation-composition: add` on the desktop): x
; stays 5 px while y goes from old - new to 0.
(test "Parity flip_own"
  (setup
    (app "tests/parity/flip/flip_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-css (css "#o1") transform "matrix(1, 0, 0, 1, 5, 0)")
    (expect-animating false)
    (click (css "#orev"))
    (expect-css (css "#o1") transform "matrix(1, 0, 0, 1, 5, -20)")
    (expect-css (css "#o2") transform "matrix(1, 0, 0, 1, 5, 20)")
    (advance 100)
    (expect-css (css "#o1") transform "matrix(1, 0, 0, 1, 5, -10)")
    (expect-css (css "#o2") transform "matrix(1, 0, 0, 1, 5, 10)")
    ; A second reverse at 100 ms: each item starts where it is now and goes back, still on its own
    ; transform.
    (click (css "#orev"))
    (expect-css (css "#o1") transform "matrix(1, 0, 0, 1, 5, 10)")
    (expect-css (css "#o2") transform "matrix(1, 0, 0, 1, 5, -10)")
    (advance 100)
    (expect-css (css "#o1") transform "matrix(1, 0, 0, 1, 5, 5)")
    (advance 100)
    ; The end: the own transform alone.
    (expect-css (css "#o1") transform "matrix(1, 0, 0, 1, 5, 0)")
    (expect-css (css "#o2") transform "matrix(1, 0, 0, 1, 5, 0)")
    (expect-animating false)
    (expect-law)))
