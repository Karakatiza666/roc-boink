; examples/macos/stopwatch/specs/reload.scm on the web app (examples/stopwatch_l3/app.roc) and
; its DVUI twin (examples/dvui/stopwatch_l3/stopwatch.roc), with `#clock` for the time (and `expect-count
; ... 1` for `expect-visible`, as initial.scm). A lap the setup put in the store shows from
; the start. A reload loads the page again (a fresh start on native, Blitz and DVUI): the running
; watch is gone, and the lap it kept in the store comes back. The store is seeded before the
; first load only, so a reload keeps what the app wrote.
(test "Stopwatch: reload keeps the laps"
  (setup
    (app "examples/stopwatch_l3/app.roc")
    (app "examples/dvui/stopwatch_l3/stopwatch.roc" dvui)
    (hosts native web blitz dvui dvui-walk)
    (seed 1)
    (local-storage "laps" "50"))
  (steps
    (expect-count (text "Lap 1: 0:00.50") 1)
    (click (role button :name "Start"))
    (advance 300)
    (click (role button :name "Lap"))
    (expect-storage "laps" "50\n30")
    (reload)
    (expect-subs 0)
    (expect-text (css "#clock") "0:00.00")
    (expect-count (role button :name "Start") 1)
    (expect-count (text "Lap 2: 0:00.30") 1)
    (expect-count (text "2 laps") 1)
    (click (role button :name "Start"))
    (advance 200)
    (expect-text (css "#clock") "0:00.20")
    (click (role button :name "Stop"))
    (click (role button :name "Reset"))
    (expect-no-storage "laps")
    (expect-law)))
