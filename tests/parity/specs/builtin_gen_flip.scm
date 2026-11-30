; tests/parity/builtin/builtin_gen_flip.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the
; web and desktop runners with the same lines. Step E1 (docs/ANIMATION_ENGINES.md 3.1): a
; `keyframes` FLIP (`--boink-dx`, `--boink-dy`, `--boink-sx`, `--boink-sy` bound by the host)
; gives the values of `flip` (flip_reorder.txt). The items are 20 px high: a reverse moves #ga
; 60 px down, #gb 20 down, #gc 20 up, #gd 60 up.
(test "Parity builtin_gen_flip"
  (setup
    (app "tests/parity/builtin/builtin_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#toggle4"))
    (advance 200)
    (expect-animating false)
    (click (css "#grev"))
    (expect-css (css "#ga") transform "matrix(1, 0, 0, 1, 0, -60)")
    (expect-css (css "#gb") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#gc") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#gd") transform "matrix(1, 0, 0, 1, 0, 60)")
    (advance 100)
    (expect-css (css "#ga") transform "matrix(1, 0, 0, 1, 0, -30)")
    (expect-css (css "#gb") transform "matrix(1, 0, 0, 1, 0, -10)")
    (expect-css (css "#gd") transform "matrix(1, 0, 0, 1, 0, 30)")
    (expect-animating true)
    ; A second reorder at 100 ms: each item starts where it is now (half way) and goes back.
    (click (css "#grev"))
    (expect-css (css "#ga") transform "matrix(1, 0, 0, 1, 0, 30)")
    (expect-css (css "#gb") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#gd") transform "matrix(1, 0, 0, 1, 0, -30)")
    (advance 100)
    (expect-css (css "#ga") transform "matrix(1, 0, 0, 1, 0, 15)")
    (expect-css (css "#gd") transform "matrix(1, 0, 0, 1, 0, -15)")
    (advance 100)
    (expect-css (css "#ga") transform "none")
    (expect-css (css "#gb") transform "none")
    (expect-css (css "#gd") transform "none")
    (expect-animating false)
    (expect-law)))
