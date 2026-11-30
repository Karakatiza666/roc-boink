; tests/parity/builtin/builtin_gen_leave.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the
; web and desktop runners with the same lines. Step E1 (docs/ANIMATION_ENGINES.md 3.5): a
; `keyframes` FLIP with a leaving item, with the values of flip_leave.txt. #gb leaves with the
; `keyframes` fade (200 ms); it leaves the flow at its place, so #gc and #gd slide up at once.
; A reverse at 100 ms: d c a.
(test "Parity builtin_gen_leave"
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
    (expect-count (css "#gb") 1)
    (expect-css (css "#gb") position "absolute")
    (expect-css (css "#gb") opacity "1")
    (expect-css (css "#ga") transform "none")
    (expect-css (css "#gc") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#gd") transform "matrix(1, 0, 0, 1, 0, 20)")
    (advance 100)
    (expect-css (css "#gb") opacity "0.5")
    (expect-css (css "#gc") transform "matrix(1, 0, 0, 1, 0, 10)")
    (click (css "#grev"))
    (expect-count (css "#gb") 1)
    (expect-css (css "#gb") opacity "0.5")
    (expect-css (css "#gc") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#gd") transform "matrix(1, 0, 0, 1, 0, 50)")
    (expect-css (css "#ga") transform "matrix(1, 0, 0, 1, 0, -40)")
    (advance 100)
    (expect-count (css "#gb") 0)
    (expect-css (css "#gd") transform "matrix(1, 0, 0, 1, 0, 25)")
    (expect-css (css "#ga") transform "matrix(1, 0, 0, 1, 0, -20)")
    (advance 100)
    (expect-css (css "#ga") transform "none")
    (expect-css (css "#gd") transform "none")
    (expect-animating false)
    (expect-law)))
