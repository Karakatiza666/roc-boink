; Converted from tests/desktop/queue/frames.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Step A9 (docs/ANIMATION_DESIGN.md 8.7.5): several `frame`
; subscriptions in one frame fire in SUB order; one that an earlier fire of the same frame
; unmounted does not fire; one that a fire mounted waits for the next frame; a fire that
; unmounts its own subscription is the last.
(test "Desktop queue/frames"
  (setup
    (app "tests/desktop/queue/frames.roc")
    (hosts desktop))
  (steps
    (size 200 300)
    (click (css "#start"))
    (expect-subs 2)
    (advance 0)
    (expect-text (css "#log") "/a0/b0")
    (advance 10)
    (expect-text (css "#log") "/a0/b0/a10")
    (expect-subs 1)
    (advance 10)
    (expect-text (css "#log") "/a0/b0/a10/a20")
    (expect-subs 2)
    (advance 10)
    (expect-text (css "#log") "/a0/b0/a10/a20/a30/c30")
    (expect-subs 0)
    (expect-frames 6)
    (expect-animating false)
    (advance 10)
    (expect-frames 6)
    (expect-law)))
