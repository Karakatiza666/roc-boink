; tests/parity/builtin/builtin_gen.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web
; and desktop runners with the same lines. Step E1 (docs/ANIMATION_ENGINES.md 3.1): the
; generic `keyframes` kind gives the values of the old kinds at the same times
; (builtin_motion.txt): #gfade the values of #fade, #gslide (its open state
; `var(--boink-m-PROP)`, measured before the play) the values of #slide. The items #ga to #gd
; have an intro `always global`: they play when #gen mounts. 200 ms linear.
(test "Parity builtin_gen"
  (setup
    (app "tests/parity/builtin/builtin_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-keyframes 0)
    (click (css "#toggle4"))
    (expect-count (css "#gfade") 1)
    (expect-css (css "#gfade") opacity "0")
    (expect-no-attr (css "#gfade") data-closed)
    (expect-no-attr (css "#gfade") data-enter)
    (expect-css (css "#ga") opacity "0")
    (advance 100)
    (expect-css (css "#gfade") opacity "0.5")
    (expect-css (css "#gslide") height "10px")
    (expect-css (css "#gslide") overflow "hidden")
    (expect-css (css "#ga") opacity "0.5")
    (advance 100)
    (expect-css (css "#gfade") opacity "1")
    (expect-css (css "#gslide") height "20px")
    (expect-css (css "#gslide") overflow "visible")
    (expect-css (css "#ga") opacity "1")
    (expect-animating false)
    ; 4 specs: #gfade (also the outro of the items), #gslide, the FLIP, the intro of the items.
    (expect-keyframes 4)
    (expect-law)
    ; The outro: to the closed state. The outro of the items is not global: they do not play.
    (click (css "#toggle4"))
    (advance 100)
    (expect-count (css "#gfade") 1)
    (expect-css (css "#gfade") opacity "0.5")
    (expect-css (css "#gslide") height "10px")
    (expect-css (css "#gslide") overflow "hidden")
    (expect-css (css "#ga") opacity "1")
    (advance 50)
    (expect-css (css "#gfade") opacity "0.25")
    (expect-css (css "#gslide") height "5px")
    (advance 50)
    (expect-count (css "#gen") 0)
    (expect-animating false)
    ; The specs are parsed once, when their templates arrive.
    (click (css "#toggle4"))
    (advance 200)
    (click (css "#toggle4"))
    (advance 200)
    (expect-count (css "#gen") 0)
    (expect-keyframes 4)
    (expect-law)))
