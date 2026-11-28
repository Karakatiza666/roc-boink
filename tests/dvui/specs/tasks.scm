; The task layer of the desktop and DVUI drivers (the engine and the walk) in its simulation (docs/BOINK_SPECS.md 6.3,
; SP3b): `(seed N)` (the old `sim N`), a task node and its name, the task layer's own lines
; (`host`: `expect running`, `expect file`, `route`), a file of the setup with a carriage
; return in it (the `\r` the step lines escape), `advance` on the simulation's clock.
; `ctx.after!` is a sleep there: a task until it ends.
(test "Tasks: a task node, a timer and a file in the simulation"
  (setup
    (app "tests/spec/timers.roc")
    (app "tests/dvui/apps/spec_timers.roc" dvui)
    (seed 3)
    (file "notes.txt" "text/plain" "one\rtwo"))
  (steps
    (expect-tasks "wait ")
    (only desktop dvui dvui-walk
      (host expect running 1)
      (host expect file "notes.txt" "one\rtwo")
      (host route GET "http://a.test/x" 200 "ok"))
    (click (role button :name "Later"))
    (only desktop dvui dvui-walk (host expect running 2))
    (advance 500)
    (expect-text (css "#count") "count 1")
    (only desktop dvui dvui-walk (host expect running 1))
    (advance 500)
    (only desktop dvui dvui-walk (host expect running 0))
    (expect-law)))
