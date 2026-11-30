; tests/parity/builtin/builtin_gen_back.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the
; web and desktop runners with the same lines. Step E1 (docs/ANIMATION_ENGINES.md 3.5): a
; `keyframes` FLIP after a revival, with the values of flip_revive.txt. #gb leaves and comes
; back first at 100 ms of its outro: it goes back into the flow and slides 20 px up; its
; opacity goes back up from 0.5 (its intro, `always global`).
(test "Parity builtin_gen_back"
  (setup
    (app "tests/parity/builtin/builtin_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#toggle4"))
    (advance 200)
    (expect-animating false)
    (click (css "#gdrop"))
    (advance 100)
    (expect-css (css "#gb") opacity "0.5")
    (expect-css (css "#gb") position "absolute")
    (click (css "#gback"))
    (expect-count (css "#gb") 1)
    (expect-css (css "#gb") position "static")
    (expect-no-attr (css "#gb") style)
    (expect-css (css "#gb") opacity "0.5")
    (expect-css (css "#gb") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#ga") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#gc") transform "matrix(1, 0, 0, 1, 0, -10)")
    (expect-css (css "#gd") transform "matrix(1, 0, 0, 1, 0, -10)")
    (advance 100)
    (expect-css (css "#gb") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#gb") opacity "1")
    (expect-css (css "#ga") transform "matrix(1, 0, 0, 1, 0, -10)")
    (advance 100)
    (expect-css (css "#gb") transform "none")
    (expect-animating false)
    (expect-law)
    ; It can leave again, with a full outro.
    (click (css "#gdrop"))
    (advance 200)
    (expect-count (css "#gb") 0)
    (expect-animating false)
    (expect-law)))
