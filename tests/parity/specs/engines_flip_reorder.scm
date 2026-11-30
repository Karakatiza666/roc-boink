; tests/parity/engines/engines_flip_reorder.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on
; the web and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13):
; flip_reorder.txt on html.Anim (the built-ins on the generic keyframes kind); the expected
; values are copied unchanged. Its own notes follow. Step A8 (docs/ANIMATION_DESIGN.md 8.6): a
; reorder of a keyed list with `Anim.flip` (200 ms, linear). The items are 20 px high: `#a` at
; 80, `#b` 100, `#c` 120, `#d` 140. Each moved item starts at its old place (a translate) and
; slides to its new one: half way at 100 ms, at its new place with no transform at 200 ms.
(test "Parity engines_flip_reorder"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-rect (css "#a") 0 80 100 20)
    (expect-rect (css "#d") 0 140 100 20)
    (expect-animating false)
    (click (css "#rev"))
    (expect-css (css "#a") transform "matrix(1, 0, 0, 1, 0, -60)")
    (expect-css (css "#b") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#c") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#d") transform "matrix(1, 0, 0, 1, 0, 60)")
    (expect-css (css "#a2") transform "matrix(1, 0, 0, 1, 0, -60)")
    (advance 100)
    (expect-css (css "#a") transform "matrix(1, 0, 0, 1, 0, -30)")
    (expect-css (css "#b") transform "matrix(1, 0, 0, 1, 0, -10)")
    (expect-css (css "#d") transform "matrix(1, 0, 0, 1, 0, 30)")
    (expect-animating true)
    ; A second reorder at 100 ms: each item starts where it is now (half way) and goes back.
    (click (css "#rev"))
    (expect-css (css "#a") transform "matrix(1, 0, 0, 1, 0, 30)")
    (expect-css (css "#b") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#d") transform "matrix(1, 0, 0, 1, 0, -30)")
    (advance 100)
    (expect-css (css "#a") transform "matrix(1, 0, 0, 1, 0, 15)")
    (expect-css (css "#d") transform "matrix(1, 0, 0, 1, 0, -15)")
    (advance 100)
    ; The end: the exact places, no transform.
    (expect-css (css "#a") transform "none")
    (expect-css (css "#b") transform "none")
    (expect-css (css "#d") transform "none")
    (expect-css (css "#a2") transform "none")
    (expect-rect (css "#a") 0 80 100 20)
    (expect-rect (css "#b") 0 100 100 20)
    (expect-rect (css "#c") 0 120 100 20)
    (expect-rect (css "#d") 0 140 100 20)
    (expect-rect (css "#a2") 0 160 100 20)
    (expect-animating false)
    (expect-law)
    ; A reorder, then its end: the new places.
    (click (css "#rev"))
    (advance 200)
    (expect-rect (css "#d") 0 80 100 20)
    (expect-rect (css "#a") 0 140 100 20)
    (expect-css (css "#a") transform "none")
    (expect-animating false)
    (expect-law)))
