; examples/macos/stopwatch/specs/start-stop-reset.scm on the web app (examples/stopwatch_l3/app.roc)
; and its DVUI twin (examples/dvui/stopwatch_l3/stopwatch.roc), with `#clock` for the time (and
; `expect-count ... 1` for `expect-visible`, as initial.scm). While the watch runs, `every`
; ticks each hundredth on the test clock, so each tick adds exactly the time the spec moves
; it on. A lap goes to the store; Stop keeps the time; Reset clears the time, the laps and
; the store.
(test "Stopwatch: start, lap, stop, reset"
  (setup
    (app "examples/stopwatch_l3/app.roc")
    (app "examples/dvui/stopwatch_l3/stopwatch.roc" dvui)
    (hosts native web blitz dvui dvui-walk)
    (seed 1))
  (steps
    (click (role button :name "Start"))
    (expect-subs 1)
    (advance 1250)
    (expect-text (css "#clock") "0:01.25")
    (click (role button :name "Lap"))
    (expect-storage "laps" "125")
    (expect-count (text "Lap 1: 0:01.25") 1)
    (expect-count (text "1 lap") 1)
    (advance 500)
    (click (role button :name "Stop"))
    (expect-subs 0)
    (expect-text (css "#clock") "0:01.75")
    (expect-disabled (role button :name "Lap") true)
    (advance 1000)
    (expect-text (css "#clock") "0:01.75")
    (click (role button :name "Reset"))
    (expect-text (css "#clock") "0:00.00")
    (expect-count (text "Press Lap while the watch runs.") 1)
    (expect-no-storage "laps")
    (expect-law)))
