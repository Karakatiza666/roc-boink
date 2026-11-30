; examples/macos/stopwatch_tpl/specs/initial.scm on the web app (examples/stopwatch.roc), with
; `#clock` for the time: a fresh stopwatch reads zero, with Lap disabled and no laps, and its
; store holds no laps. Desktop and DVUI wait for their storage (BOINK_CONSOLIDATE ST1).
(test "Stopwatch: initial"
  (setup
    (app "examples/stopwatch.roc")
    (hosts native web))
  (steps
    (expect-text (css "#clock") "0:00.00")
    (expect-disabled (role button :name "Lap") true)
    (expect-visible (role button :name "Start"))
    (expect-visible (text "Press Lap while the watch runs."))
    (expect-no-storage "laps")
    (expect-law)))
