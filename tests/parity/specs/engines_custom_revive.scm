; tests/parity/engines/engines_custom_revive.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on
; the web and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13):
; builtin_custom_revive.txt on html.Anim (the built-ins on the generic keyframes kind); the
; expected values are copied unchanged. Its own notes follow. Step D4b
; (docs/ANIMATION_DESIGN.md 8.5.7): revival of `Anim.custom`. Shown again at 100 ms of its
; outro (t = 0.5), the intro starts at the progress the outro had reached.
(test "Parity engines_custom_revive"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#toggle3"))
    (advance 400)
    (expect-animating false)
    (click (css "#toggle3"))
    (advance 100)
    (expect-css (css "#cust") opacity "0.5")
    (click (css "#toggle3"))
    (expect-count (css "#cust") 1)
    (expect-css (css "#cust") opacity "0.5")
    (expect-css (css "#cust") transform "matrix(1, 0, 0, 1, 20, 0)")
    (advance 50)
    (expect-css (css "#cust") opacity "0.75")
    (expect-css (css "#cust") transform "matrix(1, 0, 0, 1, 10, 0)")
    (advance 50)
    (expect-css (css "#cust") opacity "1")
    (expect-css (css "#cust") transform "none")
    (expect-count (css "#cust") 1)
    (expect-animating false)
    ; Hidden during the intro (at 50 ms, t = 0.25): the outro goes back down from there.
    (click (css "#toggle3"))
    (advance 400)
    (click (css "#toggle3"))
    (advance 50)
    (expect-css (css "#cust") opacity "0.25")
    (click (css "#toggle3"))
    (expect-css (css "#cust") opacity "0.25")
    (advance 25)
    (expect-css (css "#cust") opacity "0.125")
    (advance 50)
    (expect-count (css "#box3") 0)
    (expect-animating false)
    (expect-law)))
