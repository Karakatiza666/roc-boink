; WK1: a model write by a template handler wakes a task that waits in `io.when!`, as a task
; write does (tests/spec/wake_tpl). Park starts the task; it writes "waits" and waits for `go`,
; which only the Go handler writes. Native starts no tasks.
(test "io.when!: a handler's write wakes the waiting task"
  (setup
    (app "tests/spec/wake_tpl/app.roc")
    (app "tests/dvui/apps/wake_tpl/app.roc" dvui)
    (app "tests/macos/wake_tpl/app.roc" macos)
    (seed 1)
    (hosts web blitz dvui macos))
  (steps
    (click (role button :name "Park"))
    (expect-text (css "#log") "waits")
    (click (role button :name "Go"))
    (expect-text (css "#log") "woke")
    (expect-law)))
