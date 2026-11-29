; A reload starts a fresh engine: the running watch is gone, and the lap it kept in the store
; comes back (upstream tests/specs/reload.scm, which keeps no laps). A lap the setup put in
; the store shows from the start.
(test "Stopwatch: reload keeps the laps"
  (setup
    (app "examples/macos/stopwatch_tpl/app.roc" macos)
    (local-storage "laps" "50"))
  (steps
    (expect-visible (text "Lap 1: 0:00.50"))
    (click (role button :name "Start"))
    (advance 300)
    (click (role button :name "Lap"))
    (expect-storage "laps" "50\n30")
    (reload)
    (expect-subs 0)
    (expect-text (css "text" :nth 0) "0:00.00")
    (expect-visible (role button :name "Start"))
    (expect-visible (text "Lap 2: 0:00.30"))
    (expect-visible (text "2 laps"))
    (click (role button :name "Start"))
    (advance 200)
    (expect-text (css "text" :nth 0) "0:00.20")
    (click (role button :name "Stop"))
    (click (role button :name "Reset"))
    (expect-no-storage "laps")
    (expect-law)))
