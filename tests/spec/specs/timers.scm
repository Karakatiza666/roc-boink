; A timer on the virtual clock (docs/BOINK_SPECS.md 6.3, SP3b), on all four runners with
; the same lines: `ctx.after!` is a timer on native and the web, whose clocks `advance`
; moves; on the desktop and DVUI drivers it is a sleep on the task layer's simulation
; (`seed`), whose clock `advance` moves. Native and the web ignore the seed and the file
; (a file of the task layer's simulated file system; tests/dvui/specs/tasks.scm reads it).
(test "Timers: a click counts up after 500 ms"
  (setup
    (app "tests/spec/timers.roc")
    (app "tests/dvui/apps/spec_timers.roc" dvui)
    (seed 3)
    (file "notes.txt" "text/plain" "one\rtwo"))
  (steps
    (expect-text (css "#count") "count 0")
    (click (role button :name "Later"))
    (advance 499)
    (expect-text (css "#count") "count 0")
    (advance 1)
    (expect-text (css "#count") "count 1")
    (expect-law)))
