; tests/parity/engines/engines_flip_leave.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on
; the web and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13):
; flip_leave.txt on html.Anim (the built-ins on the generic keyframes kind); the expected
; values are copied unchanged. Its own notes follow. Step A8 (docs/ANIMATION_DESIGN.md 8.6):
; FLIP with a leaving item. `#b` leaves with its fade outro (200 ms, linear); it leaves the
; flow at its place (position absolute), so `#c` and `#d` slide up at once. A reorder during
; the leave moves the others from where they are; the leaving item stays at its place until
; its outro ends.
(test "Parity engines_flip_leave"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#drop"))
    (expect-count (css "#b") 1)
    (expect-css (css "#b") position "absolute")
    (expect-rect (css "#b") 0 100 100 20)
    (expect-css (css "#b") opacity "1")
    (expect-css (css "#a") transform "none")
    (expect-css (css "#c") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#d") transform "matrix(1, 0, 0, 1, 0, 20)")
    ; `#list2` has no outro: `#b2` went at once. `#c2` slides up 40 px: 20 for `#b2`, 20 for `#b`,
    ; which left the flow of `#list` above it.
    (expect-count (css "#b2") 0)
    (expect-css (css "#c2") transform "matrix(1, 0, 0, 1, 0, 40)")
    (advance 100)
    (expect-css (css "#b") opacity "0.5")
    (expect-rect (css "#b") 0 100 100 20)
    (expect-css (css "#c") transform "matrix(1, 0, 0, 1, 0, 10)")
    ; The reorder at 100 ms: d c a. `#c` is at 110 (new place 100), `#d` at 130 (80), `#a` at 80 (120).
    (click (css "#rev"))
    (expect-count (css "#b") 1)
    (expect-rect (css "#b") 0 100 100 20)
    (expect-css (css "#b") opacity "0.5")
    (expect-css (css "#c") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#d") transform "matrix(1, 0, 0, 1, 0, 50)")
    (expect-css (css "#a") transform "matrix(1, 0, 0, 1, 0, -40)")
    (advance 100)
    ; 200 ms: the outro of `#b` ended, it is gone; the others are half way.
    (expect-count (css "#b") 0)
    (expect-css (css "#d") transform "matrix(1, 0, 0, 1, 0, 25)")
    (expect-css (css "#a") transform "matrix(1, 0, 0, 1, 0, -20)")
    (advance 100)
    (expect-css (css "#a") transform "none")
    (expect-css (css "#d") transform "none")
    (expect-rect (css "#d") 0 80 100 20)
    (expect-rect (css "#c") 0 100 100 20)
    (expect-rect (css "#a") 0 120 100 20)
    (expect-animating false)
    (expect-law)))
