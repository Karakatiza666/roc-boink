; A fresh stopwatch reads zero, with Lap disabled and no laps (upstream examples/stopwatch_l3
; tests/specs/initial.scm), and its store holds no laps.
(test "Stopwatch: initial"
  (setup
    (app "examples/macos/stopwatch/app.roc" macos))
  (steps
    (expect-text (css "text" :nth 0) "0:00.00")
    (expect-disabled (role button :name "Lap") true)
    (expect-visible (role button :name "Start"))
    (expect-visible (text "Press Lap while the watch runs."))
    (expect-no-storage "laps")
    (expect-law)))
