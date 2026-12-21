; The time example (examples/time_l3/app.roc; was tests/e2e/time_test.roc) on the test clock. An
; `every` node ticks with the clock, and a moment keeps the time of the last tick (the
; clock's, 1000). Pause hides its `show` branch: the block is freed, its timer stops and
; the level stays. Unpause mounts a new timer, which ticks again.
(test "time: an every node ticks, stops while hidden and ticks again"
  (setup
    (app "examples/time_l3/app.roc")
    (hosts native web))
  (steps
    (expect-text (css "#level") "Your excitement level for Roc: 0")
    (advance 1000)
    (expect-text (css "#level") "Your excitement level for Roc: 1")
    (click (css "#remember"))
    (expect-text (css "#moments p") "Level 1, reached at 1000")
    (click (css "#pause"))
    (expect-subs 0)
    (advance 1500)
    (expect-text (css "#level") "Your excitement level for Roc: 1")
    (click (css "#pause"))
    (expect-subs 1)
    (advance 1000)
    (expect-text (css "#level") "Your excitement level for Roc: 2")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
