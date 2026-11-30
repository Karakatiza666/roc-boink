; tests/parity/engines/engines_custom.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the
; web and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13):
; builtin_custom.txt on html.Anim (the built-ins on the generic keyframes kind); the expected
; values are copied unchanged, except the count: `expect keyframes 7`, not 3, since the lists
; of this app add 4 specs at the start (flip, flip always, the fade outro, glide). Its own
; notes follow. Step D4b (docs/ANIMATION_DESIGN.md 8.5.7): `Anim.custom` plays its keyframes
; (decoded from the spec's `frames=` token): the intro from t = 0 to 1, the outro back. #cust:
; opacity t and translateX(u * 40px) and margin-left u * 8px (a property name with a hyphen),
; 200 ms linear. #lin: a fade with the easing linear(0, 0.25 50%, 1).
(test "Parity engines_custom"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#toggle3"))
    (expect-count (css "#cust") 1)
    (expect-css (css "#cust") opacity "0")
    (expect-css (css "#cust") transform "matrix(1, 0, 0, 1, 40, 0)")
    (expect-css (css "#cust") margin-left "8px")
    (expect-css (css "#lin") opacity "0")
    (advance 100)
    (expect-css (css "#cust") opacity "0.5")
    (expect-css (css "#cust") transform "matrix(1, 0, 0, 1, 20, 0)")
    (expect-css (css "#cust") margin-left "4px")
    (expect-css (css "#lin") opacity "0.25")
    (advance 50)
    (expect-css (css "#cust") opacity "0.75")
    (expect-css (css "#cust") transform "matrix(1, 0, 0, 1, 10, 0)")
    (expect-css (css "#cust") margin-left "2px")
    (expect-css (css "#lin") opacity "0.625")
    (advance 50)
    (expect-css (css "#cust") opacity "1")
    (expect-css (css "#cust") transform "none")
    (expect-css (css "#cust") margin-left "0px")
    (expect-css (css "#lin") opacity "1")
    (expect-animating false)
    (expect-keyframes 7)
    ; The outro plays the frames back: at 50 ms, t = 0.75. #lin: progress 0.25, eased 0.125.
    (click (css "#toggle3"))
    (advance 50)
    (expect-count (css "#cust") 1)
    (expect-css (css "#cust") opacity "0.75")
    (expect-css (css "#cust") transform "matrix(1, 0, 0, 1, 10, 0)")
    (expect-css (css "#cust") margin-left "2px")
    (expect-css (css "#lin") opacity "0.875")
    (advance 100)
    (expect-css (css "#cust") opacity "0.25")
    (expect-css (css "#cust") transform "matrix(1, 0, 0, 1, 30, 0)")
    (expect-css (css "#cust") margin-left "6px")
    (expect-css (css "#lin") opacity "0.375")
    (advance 50)
    (expect-count (css "#box3") 0)
    (expect-animating false)
    ; The part's 3 specs are parsed once, when its template arrives.
    (click (css "#toggle3"))
    (advance 200)
    (click (css "#toggle3"))
    (advance 200)
    (expect-count (css "#box3") 0)
    (expect-keyframes 7)
    (expect-law)))
