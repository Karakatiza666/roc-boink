; tests/parity/engines/engines_flip_remove.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on
; the web and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13):
; flip_remove.txt on html.Anim (the built-ins on the generic keyframes kind); the expected
; values are copied unchanged. Its own notes follow. Step A8 (docs/ANIMATION_DESIGN.md 8.6):
; an item removes itself (`Html.on_click_remove`, the engine's drop-self path, not a
; reconcile). `#c` leaves the flow at its place; `#d` slides up.
(test "Parity engines_flip_remove"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#c>.rm"))
    (expect-count (css "#c") 1)
    (expect-css (css "#c") position "absolute")
    (expect-rect (css "#c") 0 120 100 20)
    (expect-css (css "#d") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#a") transform "none")
    (advance 100)
    (expect-css (css "#d") transform "matrix(1, 0, 0, 1, 0, 10)")
    (advance 100)
    (expect-count (css "#c") 0)
    (expect-css (css "#d") transform "none")
    (expect-rect (css "#d") 0 120 100 20)
    (expect-animating false)
    (expect-law)))
