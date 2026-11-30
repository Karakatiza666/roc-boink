; examples/macos/stopwatch_tpl/specs/reload.scm on the web app (examples/stopwatch.roc), with
; `#clock` for the time. A lap the setup put in the store shows from the start. A reload
; loads the page again (a fresh start on native): the running watch is gone, and the lap it
; kept in the store comes back. The store is seeded before the first load only, so a reload
; keeps what the app wrote.
(test "Stopwatch: reload keeps the laps"
  (setup
    (app "examples/stopwatch.roc")
    (hosts native web desktop)
    (local-storage "laps" "50"))
  (steps
    (expect-visible (text "Lap 1: 0:00.50"))
    (click (role button :name "Start"))
    (advance 300)
    (click (role button :name "Lap"))
    (expect-storage "laps" "50\n30")
    (reload)
    (expect-subs 0)
    (expect-text (css "#clock") "0:00.00")
    (expect-visible (role button :name "Start"))
    (expect-visible (text "Lap 2: 0:00.30"))
    (expect-visible (text "2 laps"))
    (click (role button :name "Start"))
    (advance 200)
    (expect-text (css "#clock") "0:00.20")
    (click (role button :name "Stop"))
    (click (role button :name "Reset"))
    (expect-no-storage "laps")
    (expect-law)))
