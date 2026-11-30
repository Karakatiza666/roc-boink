; examples/macos/stopwatch_tpl/specs/start-stop-reset.scm on the web app (examples/stopwatch.roc),
; with `#clock` for the time. While the watch runs, `every` ticks each hundredth on the test
; clock, so each tick adds exactly the time the spec moves it on. A lap goes to the store;
; Stop keeps the time; Reset clears the time, the laps and the store.
(test "Stopwatch: start, lap, stop, reset"
  (setup
    (app "examples/stopwatch.roc")
    (hosts native web desktop))
  (steps
    (click (role button :name "Start"))
    (expect-subs 1)
    (advance 1250)
    (expect-text (css "#clock") "0:01.25")
    (click (role button :name "Lap"))
    (expect-storage "laps" "125")
    (expect-visible (text "Lap 1: 0:01.25"))
    (expect-visible (text "1 lap"))
    (advance 500)
    (click (role button :name "Stop"))
    (expect-subs 0)
    (expect-text (css "#clock") "0:01.75")
    (expect-disabled (role button :name "Lap") true)
    (advance 1000)
    (expect-text (css "#clock") "0:01.75")
    (click (role button :name "Reset"))
    (expect-text (css "#clock") "0:00.00")
    (expect-visible (text "Press Lap while the watch runs."))
    (expect-no-storage "laps")
    (expect-law)))
