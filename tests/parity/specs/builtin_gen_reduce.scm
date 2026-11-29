; tests/parity/builtin/builtin_gen_reduce.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on
; the web and desktop runners with the same lines. Step E1 (docs/ANIMATION_ENGINES.md 3.5):
; under reduced motion the `keyframes` kind is instant (builtin_reduce.txt, flip_reduce.txt);
; `always` (the intro of the items) still plays.
(test "Parity builtin_gen_reduce"
  (setup
    (app "tests/parity/builtin/builtin_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (motion reduce)
    (click (css "#toggle4"))
    (expect-css (css "#gfade") opacity "1")
    (expect-animations (css "#gfade") 0)
    (expect-css (css "#gslide") height "20px")
    (expect-css (css "#ga") opacity "0")
    (advance 100)
    (expect-css (css "#ga") opacity "0.5")
    (expect-css (css "#gfade") opacity "1")
    (advance 100)
    (expect-animating false)
    ; The FLIP has no `always`: the items move at once.
    (click (css "#grev"))
    (expect-css (css "#ga") transform "none")
    (expect-css (css "#gd") transform "none")
    (expect-animating false)
    ; The outro of #gb is instant.
    (click (css "#gdrop"))
    (expect-count (css "#gb") 0)
    (expect-css (css "#ga") transform "none")
    (expect-animating false)
    (click (css "#toggle4"))
    (expect-count (css "#gen") 0)
    (expect-animating false)
    (expect-law)
    (motion no-preference)))
