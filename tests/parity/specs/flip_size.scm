; tests/parity/flip/flip_size.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. A FLIP where an item does not move but changes its size
; (docs/ANIMATION_ENGINES.md 3.1, "FLIP skip"; step E1). A `keyframes` FLIP (html.Anim's
; `flip`) plays when `sx` or `sy` is not 1, also with `dx = dy = 0`. Before (x 100): `#s1` 40,
; `#s2` 60, `#s3` 80 (100 by 20 px).
(test "Parity flip_size"
  (setup
    (app "tests/parity/flip/flip_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-rect (css "#s1") 100 40 100 20)
    (click (css "#swap"))
    ; `#s1` keeps its place and is now 50 px wide: sx = 100 / 50 = 2, sy = 1, dx = dy = 0.
    (expect-css (css "#s1") transform "matrix(2, 0, 0, 1, 0, 0)")
    (expect-css (css "#s2") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#s3") transform "matrix(1, 0, 0, 1, 0, 20)")
    (advance 100)
    (expect-css (css "#s1") transform "matrix(1.5, 0, 0, 1, 0, 0)")
    (expect-css (css "#s2") transform "matrix(1, 0, 0, 1, 0, -10)")
    (advance 100)
    (expect-css (css "#s1") transform "none")
    (expect-rect (css "#s1") 100 40 50 20)
    (expect-rect (css "#s3") 100 60 100 20)
    (expect-rect (css "#s2") 100 80 100 20)
    (expect-animating false)
    (expect-law)
    ; Back: `#s1` is 100 px wide again: sx = 50 / 100 = 0.5.
    (click (css "#unswap"))
    (expect-css (css "#s1") transform "matrix(0.5, 0, 0, 1, 0, 0)")
    (advance 100)
    (expect-css (css "#s1") transform "matrix(0.75, 0, 0, 1, 0, 0)")
    (advance 100)
    (expect-css (css "#s1") transform "none")
    (expect-rect (css "#s1") 100 40 100 20)
    (expect-rect (css "#s2") 100 60 100 20)
    (expect-animating false)
    (expect-law)))
