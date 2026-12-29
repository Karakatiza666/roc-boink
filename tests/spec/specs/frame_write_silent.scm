; The stale-hole check of the frame loop on tests/spec/frame_write with every label left out: no
; refresh looks, so a check host looks within 60 turns. `until` moves the clock by one frame of 16 ms
; for each turn, so 960 ms are at most 60 turns after the first one.
(test "frame write: every label left out is reported"
  (setup
    (app "tests/spec/frame_write/app.roc")
    (hosts web))
  (steps
    (until 10000 (expect-text (css "#turns") "turns 1"))
    (click (css "#go"))
    (click (css "#silent"))
    (until 960 (expect-promise "broken promise: frame loop: `Frame.Out.changed` left out a label: a hole changed from \"turns 1\" to \"turns 60\""))))
