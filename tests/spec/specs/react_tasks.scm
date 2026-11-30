; `expect-react`'s await and task kinds on the web, desktop and DVUI runners
; (docs/BOINK_SPECS.md 17, RT1b), on tests/spec/react.roc (tests/dvui/apps/spec_react.roc on DVUI): "ask" changes the key of
; an await whose task answers at once (an await start and a settle in its window); "stop"
; hides the task node mounted at the start (a cancel and an end; no task running after it).
; The desktop and DVUI task layers run on the simulation (`seed`); the web runner refuses
; the task layer's kinds (runtime.js keeps no task counters). Native does not run it: its
; awaits do not settle. Nor the DVUI walk: its click that restarts the await under the
; simulation fails ("the tree is dirty after DVUI settled"; RT1b finding).
(test "react tasks: awaits, settles and the task layer"
  (setup
    (app "tests/spec/react.roc")
    (app "tests/dvui/apps/spec_react.roc" dvui)
    (seed 1)
    (hosts web desktop dvui))
  (steps
    (expect-react "mount" :skip holes)
    (click (css "#ask"))
    (expect-text (css "#answer") "xy")
    (expect-react "ask")
    (click (css "#stop"))
    (expect-count (css "#ticker") 0)
    (expect-react "stop")))
