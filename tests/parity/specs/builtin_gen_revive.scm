; tests/parity/builtin/builtin_gen_revive.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on
; the web and desktop runners with the same lines. Step E1 (docs/ANIMATION_ENGINES.md 3.5):
; revival of the `keyframes` kind at the current progress, with the values of
; builtin_revive.txt. Shown again at 100 ms of its outro, the intro of #gfade and #gslide
; starts at the progress the outro had reached.
(test "Parity builtin_gen_revive"
  (setup
    (app "tests/parity/builtin/builtin_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#toggle4"))
    (advance 400)
    (expect-animating false)
    (click (css "#toggle4"))
    (advance 100)
    (expect-css (css "#gfade") opacity "0.5")
    (click (css "#toggle4"))
    (expect-count (css "#gfade") 1)
    (expect-count (css "#gen") 1)
    (expect-css (css "#gfade") opacity "0.5")
    (expect-css (css "#gslide") height "10px")
    (advance 50)
    (expect-css (css "#gfade") opacity "0.75")
    (expect-css (css "#gslide") height "15px")
    (advance 50)
    (expect-css (css "#gfade") opacity "1")
    (expect-css (css "#gslide") height "20px")
    (expect-count (css "#gfade") 1)
    (expect-animating false)
    (expect-law)
    ; A full outro after the revival.
    (click (css "#toggle4"))
    (advance 400)
    (expect-count (css "#gen") 0)
    (expect-animating false)
    (expect-law)))
