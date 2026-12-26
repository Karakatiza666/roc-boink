; The stale-hole check of the frame loop (docs/design/gpu-game-design.md 4.5) on
; tests/spec/frame_write: a label that the step leaves out of `Frame.Out.changed` is reported at
; the next labeled refresh.
(test "frame write: a label left out is reported"
  (setup
    (app "tests/spec/frame_write/app.roc")
    (hosts web))
  (steps
    (advance 16)
    (wait 10)
    (advance 16)
    (wait 10)
    (click (css "#go"))
    (click (css "#omit"))
    (advance 16)
    (advance 16)
    (advance 16)
    (advance 16)
    (advance 16)
    (advance 16)
    (advance 16)
    (advance 16)
    (advance 16)
    (advance 16)
    (wait 10)
    (expect-promise "broken promise: frame loop: `Frame.Out.changed` left out a label: a hole changed from \"slow 0\" to \"slow 2\"")
    (expect-law-fail "render slow 2, live DOM slow 0")))
