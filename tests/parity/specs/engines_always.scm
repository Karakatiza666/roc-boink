; tests/parity/engines/engines_always.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the
; web and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13):
; builtin_always.txt on html.Anim (the built-ins on the generic keyframes kind); the expected
; values are copied unchanged. Its own notes follow. Step D4b (docs/ANIMATION_DESIGN.md
; 8.5.7): under reduced motion `Anim.custom` and a `linear()` easing are instant; #glob has
; the spec of `transition:fade|global|always={{...}}` (`.global().always()`: `... always
; global`), so it still plays.
(test "Parity engines_always"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (motion reduce)
    (click (css "#toggle3"))
    (expect-css (css "#cust") opacity "1")
    (expect-css (css "#cust") transform "none")
    (expect-animations (css "#cust") 0)
    (expect-css (css "#lin") opacity "1")
    (expect-css (css "#glob") opacity "0")
    (advance 100)
    (expect-css (css "#glob") opacity "0.5")
    (expect-css (css "#cust") opacity "1")
    (advance 100)
    (expect-animating false)
    ; The leave waits for #glob only.
    (click (css "#toggle3"))
    (advance 100)
    (expect-count (css "#cust") 1)
    (expect-css (css "#cust") opacity "1")
    (expect-css (css "#glob") opacity "0.5")
    (advance 100)
    (expect-count (css "#box3") 0)
    (expect-animating false)
    (expect-law)))
