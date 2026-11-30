; tests/parity/frame/frame_tween.txt as a spec (docs/BOINK_SPECS.md 6.5, SP3e), on the web
; and desktop runners with the same lines: a linear tween of 200 ms stepped by a frame
; subscription (step A9, docs/ANIMATION_DESIGN.md 8.7). The first frame after `to` starts it
; (`advance 0`: a frame at the same time). A frame calls only the 3 holes that read `bar`
; (its show, `#bar`, `#barbox`). The subscription goes when the value settled: no frame is
; asked for after it, no update runs.
(test "Parity frame_tween: a tween stepped by a frame subscription"
  (setup
    (app "tests/parity/frame/frame_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-subs 0)
    (expect-animating false)
    (expect-text (css "#bar") "0")
    (click (css "#go"))
    (expect-subs 1)
    (expect-animating true)
    (advance 0)
    (expect-text (css "#bar") "0")
    (expect-calls 3)
    (advance 50)
    (expect-text (css "#bar") "250")
    (expect-css (css "#barbox") width "25px")
    (expect-calls 3)
    (expect-text (css "#other") "0")
    (advance 50)
    (expect-text (css "#bar") "500")
    (advance 50)
    (expect-text (css "#bar") "750")
    (expect-frames 4)
    ; A new target mid-way: from 0.75, at the next frame.
    (click (css "#back"))
    (expect-subs 1)
    (advance 0)
    (expect-text (css "#bar") "750")
    (advance 100)
    (expect-text (css "#bar") "375")
    (expect-calls 3)
    (advance 100)
    (expect-text (css "#bar") "0")
    (expect-calls 3)
    (expect-subs 0)
    (expect-animating false)
    (expect-frames 7)
    ; Idle: no frame, no update.
    (advance 1000)
    (expect-frames 7)
    (expect-text (css "#bar") "0")
    (expect-law)))
