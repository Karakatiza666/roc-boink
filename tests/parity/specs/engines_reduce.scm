; tests/parity/engines/engines_reduce.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the
; web and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13):
; builtin_reduce.txt on html.Anim (the built-ins on the generic keyframes kind); the expected
; values are copied unchanged. Its own notes follow. Step A7 (docs/ANIMATION_DESIGN.md 8.5,
; decision 4 of 8.1): under reduced motion a built-in is instant; `.always()` (#always) still
; plays. The `css` kind follows the app's CSS.
(test "Parity engines_reduce"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (motion reduce)
    (click (css "#toggle"))
    (expect-css (css "#fade") opacity "1")
    (expect-animations (css "#fade") 0)
    (expect-css (css "#fly") transform "none")
    (expect-css (css "#slide") height "20px")
    (expect-css (css "#always") opacity "0")
    (advance 100)
    (expect-css (css "#always") opacity "0.5")
    (expect-css (css "#fade") opacity "1")
    (advance 100)
    (expect-animating false)
    ; A part with only a built-in goes at once.
    (click (css "#toggle2"))
    (expect-count (css "#p2") 1)
    (expect-css (css "#p2") opacity "1")
    (expect-animating false)
    (click (css "#toggle2"))
    (expect-count (css "#p2") 0)
    (expect-count (css "#part2") 0)
    ; The leave of #box waits for #always only.
    (click (css "#toggle"))
    (advance 100)
    (expect-count (css "#fade") 1)
    (expect-css (css "#fade") opacity "1")
    (expect-css (css "#always") opacity "0.5")
    (advance 100)
    (expect-count (css "#box") 0)
    (expect-animating false)
    (expect-law)))
