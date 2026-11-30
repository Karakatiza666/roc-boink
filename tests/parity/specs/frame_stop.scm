; tests/parity/frame/frame_stop.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. Step A9 (docs/ANIMATION_DESIGN.md 8.7): a click stops
; the tween (`set` to its value), so its show unmounts the frame subscription between two
; frames: the frame it asked for is cancelled.
(test "Parity frame_stop"
  (setup
    (app "tests/parity/frame/frame_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#go"))
    (advance 0)
    (advance 50)
    (expect-text (css "#bar") "250")
    (expect-frames 2)
    (click (css "#stop"))
    (expect-subs 0)
    (expect-animating false)
    (advance 100)
    (expect-frames 2)
    (expect-text (css "#bar") "250")
    (click (css "#go"))
    (advance 0)
    (expect-frames 3)
    (advance 100)
    (expect-text (css "#bar") "625")
    (advance 100)
    (expect-text (css "#bar") "1000")
    (expect-subs 0)
    (expect-frames 5)
    (advance 500)
    (expect-frames 5)
    (expect-law)))
