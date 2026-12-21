; examples/macos/stopwatch/specs/initial.scm on the web app (examples/stopwatch_l3/app.roc) and
; its DVUI twin (examples/dvui/stopwatch_l3/stopwatch.roc), with `#clock` for the time: a fresh stopwatch
; reads zero, with Lap disabled and no laps, and its store holds no laps. `expect-count ... 1`
; for the macOS spec's `expect-visible` (the DVUI engine driver has no boxes); the seed starts
; the task layer's simulation on the Blitz and DVUI drivers (its `every` and storage tasks).
(test "Stopwatch: initial"
  (setup
    (app "examples/stopwatch_l3/app.roc")
    (app "examples/dvui/stopwatch_l3/stopwatch.roc" dvui)
    (hosts native web blitz dvui dvui-walk)
    (seed 1))
  (steps
    (expect-text (css "#clock") "0:00.00")
    (expect-disabled (role button :name "Lap") true)
    (expect-count (role button :name "Start") 1)
    (expect-count (text "Press Lap while the watch runs.") 1)
    (expect-no-storage "laps")
    (expect-law)))
