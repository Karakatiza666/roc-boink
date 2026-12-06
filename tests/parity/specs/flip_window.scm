; MC4c (docs/ANIMATION_DESIGN.md 4.7): FLIP on the rows of a windowed each, on the web and
; Blitz runners with the same lines. `#box` mounts `#r0` to `#r3` (20 px high, `#r0` at 20).
; `#ins` puts `#x` at index 1, inside the window: `#r1` and `#r2` stay mounted and slide down
; one row (200 ms, linear), `#r0` does not move, `#x` comes in, `#r3` goes out of the window.
(test "Parity flip_window: the rows of a windowed each that stay mounted slide after an insert"
  (setup
    (app "tests/parity/flip/window_web.roc")
    (bare)
    (hosts web blitz))
  (steps
    (size 200 300)
    (expect-rect (css "#r1") 0 40 100 20)
    (expect-rect (css "#r2") 0 60 100 20)
    (expect-count (css "#r3") 1)
    (expect-animating false)
    (click (css "#ins"))
    (expect-count (css "#x") 1)
    (expect-count (css "#r3") 0)
    (expect-css (css "#r1") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#r2") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#r0") transform "none")
    (advance 100)
    (expect-css (css "#r1") transform "matrix(1, 0, 0, 1, 0, -10)")
    (expect-animating true)
    (advance 100)
    (expect-css (css "#r1") transform "none")
    (expect-rect (css "#r1") 0 60 100 20)
    (expect-rect (css "#r2") 0 80 100 20)
    (expect-animating false)
    (expect-law)))
