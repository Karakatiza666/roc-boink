; tests/parity/engines/engines_revive.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the
; web and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13):
; builtin_revive.txt on html.Anim (the built-ins on the generic keyframes kind); the expected
; values are copied unchanged. Its own notes follow. Step A7 (docs/ANIMATION_DESIGN.md 8.5):
; revival of built-in kinds. Shown again at 100 ms of its outro, each element starts its intro
; at the progress it had reached, so the value goes back up from where it was (the 8.4 note).
(test "Parity engines_revive"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#toggle"))
    (advance 400)
    (expect-animating false)
    (click (css "#toggle"))
    (advance 100)
    (expect-css (css "#fade") opacity "0.5")
    (click (css "#toggle"))
    (expect-count (css "#fade") 1)
    (expect-count (css "#box") 1)
    (expect-css (css "#fade") opacity "0.5")
    (expect-css (css "#fly") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#slide") height "10px")
    (expect-css (css "#scale") transform "matrix(0.75, 0, 0, 0.75, 0, 0)")
    (expect-css (css "#blur") filter "blur(5px)")
    (expect-css (css "#def") opacity "0.75")
    (expect-css (css "#css") opacity "0.5")
    ; #mix left with fly, comes back with its fade (no fly transform), at the same progress.
    (expect-css (css "#mix") opacity "0.5")
    (expect-css (css "#mix") transform "none")
    (advance 50)
    (expect-css (css "#fade") opacity "0.75")
    (expect-css (css "#fly") transform "matrix(1, 0, 0, 1, 0, 5)")
    (expect-css (css "#slide") height "15px")
    (expect-css (css "#scale") transform "matrix(0.875, 0, 0, 0.875, 0, 0)")
    (expect-css (css "#blur") filter "blur(2.5px)")
    (expect-css (css "#def") opacity "0.875")
    (expect-css (css "#mix") opacity "0.75")
    ; +150 ms: the built-ins ended at +100; the reversed CSS transition of #css (100 ms) too.
    (advance 100)
    (expect-css (css "#fade") opacity "1")
    (expect-css (css "#fly") transform "none")
    (expect-css (css "#slide") height "20px")
    (expect-css (css "#def") opacity "1")
    (expect-css (css "#mix") opacity "1")
    (expect-count (css "#fade") 1)
    (expect-animating false)
    (expect-law)
    ; A full outro after the revival.
    (click (css "#toggle"))
    (advance 400)
    (expect-count (css "#box") 0)
    (expect-animating false)
    (expect-law)))
