; tests/parity/engines/engines_user.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web
; and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13): a user
; transition, `swish` of engines_web.roc, written on `Anim.keyframes`: opacity 0, 0.8, 1 and
; translateX 40, 10, 0 px at 0, 50 and 100 % (200 ms, linear). The frames are exact: between
; two frames the value is linear in the time. The counter: one parse per spec text. The 4
; specs of the lists at the start, then swish.
(test "Parity engines_user"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-keyframes 4)
    (click (css "#toggle5"))
    (expect-count (css "#user") 1)
    (expect-css (css "#user") opacity "0")
    (expect-css (css "#user") transform "matrix(1, 0, 0, 1, 40, 0)")
    (advance 50)
    (expect-css (css "#user") opacity "0.4")
    (expect-css (css "#user") transform "matrix(1, 0, 0, 1, 25, 0)")
    (advance 50)
    (expect-css (css "#user") opacity "0.8")
    (expect-css (css "#user") transform "matrix(1, 0, 0, 1, 10, 0)")
    (advance 50)
    (expect-css (css "#user") opacity "0.9")
    (expect-css (css "#user") transform "matrix(1, 0, 0, 1, 5, 0)")
    (advance 50)
    (expect-css (css "#user") opacity "1")
    (expect-css (css "#user") transform "none")
    (expect-animating false)
    (expect-law)
    ; The outro plays the frames back.
    (click (css "#toggle5"))
    (advance 50)
    (expect-count (css "#user") 1)
    (expect-css (css "#user") opacity "0.9")
    (expect-css (css "#user") transform "matrix(1, 0, 0, 1, 5, 0)")
    (advance 50)
    (expect-css (css "#user") opacity "0.8")
    (expect-css (css "#user") transform "matrix(1, 0, 0, 1, 10, 0)")
    ; Revival at 100 ms of the outro: the intro goes on from the same place.
    (click (css "#toggle5"))
    (expect-count (css "#user") 1)
    (expect-css (css "#user") opacity "0.8")
    (expect-css (css "#user") transform "matrix(1, 0, 0, 1, 10, 0)")
    (advance 50)
    (expect-css (css "#user") opacity "0.9")
    (expect-css (css "#user") transform "matrix(1, 0, 0, 1, 5, 0)")
    (advance 50)
    (expect-css (css "#user") opacity "1")
    (expect-css (css "#user") transform "none")
    (expect-animating false)
    ; Gone at the end of a full outro.
    (click (css "#toggle5"))
    (advance 150)
    (expect-count (css "#user") 1)
    (expect-css (css "#user") opacity "0.4")
    (expect-css (css "#user") transform "matrix(1, 0, 0, 1, 25, 0)")
    (advance 50)
    (expect-count (css "#user") 0)
    (expect-count (css "#box5") 0)
    (expect-animating false)
    (expect-keyframes 5)
    (expect-law)))
