; tests/parity/engines/engines_flip_revive.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on
; the web and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13):
; flip_revive.txt on html.Anim (the built-ins on the generic keyframes kind); the expected
; values are copied unchanged. Its own notes follow. Step A8 (docs/ANIMATION_DESIGN.md 8.6):
; FLIP after a revival. `#b` leaves (fade, 200 ms) and comes back first at 100 ms of its
; outro: it goes back into the flow and slides from its place (100) to its new one (80); its
; opacity goes back up from 0.5 (A5, A7).
(test "Parity engines_flip_revive"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#drop"))
    (advance 100)
    (expect-css (css "#b") opacity "0.5")
    (expect-css (css "#b") position "absolute")
    (click (css "#back"))
    (expect-count (css "#b") 1)
    (expect-css (css "#b") position "static")
    (expect-no-attr (css "#b") style)
    (expect-css (css "#b") opacity "0.5")
    (expect-css (css "#b") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#a") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#c") transform "matrix(1, 0, 0, 1, 0, -10)")
    (expect-css (css "#d") transform "matrix(1, 0, 0, 1, 0, -10)")
    (advance 100)
    (expect-css (css "#b") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#b") opacity "1")
    (expect-css (css "#a") transform "matrix(1, 0, 0, 1, 0, -10)")
    (advance 100)
    (expect-css (css "#b") transform "none")
    (expect-rect (css "#b") 0 80 100 20)
    (expect-rect (css "#a") 0 100 100 20)
    (expect-rect (css "#c") 0 120 100 20)
    (expect-rect (css "#d") 0 140 100 20)
    (expect-rect (css "#b2") 0 160 100 20)
    (expect-animating false)
    (expect-law)
    ; It can leave again, with a full outro.
    (click (css "#drop"))
    (advance 200)
    (expect-count (css "#b") 0)
    (expect-rect (css "#a") 0 80 100 20)
    (expect-animating false)
    (expect-law)))
