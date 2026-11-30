; tests/parity/frame/frame_spring.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web
; and desktop runners with the same lines. Step A9 (docs/ANIMATION_DESIGN.md 8.7): a
; critically damped spring (stiffness 100, damping 20) from 0 to 100: 100 (1 - (1 + 10 s)
; e^(-10 s)) at s seconds after the first frame. A frame calls the 2 holes that read `spring`.
; It settles (distance and velocity under 0.01) at its own time; then the subscription goes
; and the host is idle.
(test "Parity frame_spring"
  (setup
    (app "tests/parity/frame/frame_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#kick"))
    (expect-subs 1)
    (advance 0)
    (expect-text (css "#spring") "0")
    (expect-calls 2)
    (advance 100)
    (expect-text (css "#spring") "26424")
    (expect-calls 2)
    (advance 100)
    (expect-text (css "#spring") "59399")
    (advance 100)
    (expect-text (css "#spring") "80085")
    (advance 100)
    (expect-text (css "#spring") "90842")
    (expect-text (css "#bar") "0")
    (until 2000 (expect-subs 0))
    (expect-text (css "#spring") "100000")
    (expect-animating false)
    (expect-law)))
