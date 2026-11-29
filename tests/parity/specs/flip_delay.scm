; tests/parity/flip/flip_delay.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. Step E4 (docs/ANIMATION_ENGINES.md 12.3): a FLIP with a
; delay. `#p1` (y 140 px) and `#p2` (160 px), at x 100, have `Anim.flip({ duration: 200,
; delay: 100, easing: "linear" })`. During the delay each item holds its old place (the first
; frame, fill `backwards`); then it slides to its new one in 200 ms: half way at 200 ms, no
; transform at 300 ms.
(test "Parity flip_delay"
  (setup
    (app "tests/parity/flip/flip_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-rect (css "#p1") 100 140 100 20)
    (expect-rect (css "#p2") 100 160 100 20)
    (expect-animating false)
    (click (css "#prev"))
    (expect-css (css "#p1") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#p2") transform "matrix(1, 0, 0, 1, 0, 20)")
    (advance 50)
    (expect-css (css "#p1") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#p2") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-animating true)
    (advance 50)
    (expect-css (css "#p1") transform "matrix(1, 0, 0, 1, 0, -20)")
    (advance 50)
    (expect-css (css "#p1") transform "matrix(1, 0, 0, 1, 0, -15)")
    (expect-css (css "#p2") transform "matrix(1, 0, 0, 1, 0, 15)")
    (advance 50)
    (expect-css (css "#p1") transform "matrix(1, 0, 0, 1, 0, -10)")
    (expect-css (css "#p2") transform "matrix(1, 0, 0, 1, 0, 10)")
    (advance 50)
    (expect-css (css "#p1") transform "matrix(1, 0, 0, 1, 0, -5)")
    (expect-animating true)
    (advance 50)
    ; The end at 300 ms: the new places, no transform.
    (expect-css (css "#p1") transform "none")
    (expect-css (css "#p2") transform "none")
    (expect-rect (css "#p1") 100 160 100 20)
    (expect-rect (css "#p2") 100 140 100 20)
    (expect-animating false)
    (expect-law)
    ; A reverse back, then a reverse during its delay: each item is still held at its old place,
    ; which is its new place again, so nothing moves.
    (click (css "#prev"))
    (advance 50)
    (expect-css (css "#p1") transform "matrix(1, 0, 0, 1, 0, 20)")
    (click (css "#prev"))
    (expect-css (css "#p1") transform "none")
    (expect-css (css "#p2") transform "none")
    (advance 300)
    (expect-css (css "#p1") transform "none")
    (expect-rect (css "#p1") 100 160 100 20)
    (expect-animating false)
    (expect-law)))
