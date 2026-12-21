; A task's port calls (examples/tasks_l3/app.roc, the "port" button: `aw.port_call!("double", "21")`,
; then `aw.port_call!("missing", "1")`). The spec answers each call by its place, as the
; page's `app.onPortCall` handlers would: the first with "42", the second fails, so the task
; reads "no reply" (`NoReply`).
(test "Tasks: port calls get the spec's answers by their place"
  (setup
    (app "examples/tasks_l3/app.roc")
    (hosts native web))
  (steps
    (answer-port 1 reply "42")
    (answer-port 2 throw "no handler")
    (click (css "#port"))
    (expect-text (css "#port-out") "port: 42 no reply")
    (expect-law)))
