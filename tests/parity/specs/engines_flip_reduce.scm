; tests/parity/engines/engines_flip_reduce.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on
; the web and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13):
; flip_reduce.txt on html.Anim (the built-ins on the generic keyframes kind); the expected
; values are copied unchanged. Its own notes follow. Step A8 (docs/ANIMATION_DESIGN.md 8.6):
; under reduced motion the items of `#list` move at once; `#list2` (`.always()`) still slides.
; The fade outro of `#b` is instant too.
(test "Parity engines_flip_reduce"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (motion reduce)
    (click (css "#rev"))
    (expect-css (css "#a") transform "none")
    (expect-rect (css "#a") 0 140 100 20)
    (expect-rect (css "#d") 0 80 100 20)
    (expect-css (css "#a2") transform "matrix(1, 0, 0, 1, 0, -60)")
    (advance 100)
    (expect-css (css "#a2") transform "matrix(1, 0, 0, 1, 0, -30)")
    (advance 100)
    (expect-css (css "#a2") transform "none")
    (expect-animating false)
    ; d c b a; `#b` goes at once, `#a` moves up at once.
    (click (css "#drop"))
    (expect-count (css "#b") 0)
    (expect-css (css "#a") transform "none")
    (expect-rect (css "#a") 0 120 100 20)
    ; `#a2` slides up 40 px: `#b2` and `#b` went.
    (expect-css (css "#a2") transform "matrix(1, 0, 0, 1, 0, 40)")
    (advance 200)
    (expect-animating false)
    (expect-law)
    (motion no-preference)))
