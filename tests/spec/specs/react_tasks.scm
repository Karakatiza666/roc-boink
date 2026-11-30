; `expect-react`'s await and task kinds on the web, desktop and DVUI runners
; (docs/BOINK_SPECS.md 17, RT1b), on tests/spec/react.roc (tests/dvui/apps/spec_react.roc on DVUI): "ask" changes the key of
; an await whose task answers at once (an await start and a settle in its window); "stop"
; hides the task node mounted at the start (a cancel and an end; no task running after it).
; The desktop and DVUI task layers run on the simulation (`seed`), the DVUI walk's too: a
; walk step runs the tasks it started, then the frames that walk their writes (WK1: "ask"'s
; await settles after the click's frames). The web runner refuses the task layer's kinds
; (runtime.js keeps no task counters). Native does not run it: its awaits do not settle.
(test "react tasks: awaits, settles and the task layer"
  (setup
    (app "tests/spec/react.roc")
    (app "tests/dvui/apps/spec_react.roc" dvui)
    (seed 1)
    (hosts web desktop dvui dvui-walk))
  (steps
    (expect-react "mount" :skip holes)
    (click (css "#ask"))
    (expect-text (css "#answer") "xy")
    (expect-react "ask")
    (click (css "#stop"))
    (expect-count (css "#ticker") 0)
    (expect-react "stop")))
