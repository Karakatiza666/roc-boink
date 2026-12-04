; TW1: a trap in one task ends that task only (tests/spec/task_trap.roc). One handler starts a
; task that crashes at once and then a task that waits in `when!`: the second starts before JS
; ends the crashed one (`task_abort` runs in a later promise job), and it is waiting when the
; abort runs. Two older tasks wait meanwhile: one in `when!`, which wakes at every update, and
; one that never resumes (a sleep the test clock never reaches). All but the crashed task go on.
(test "Task trap: a crash at a task's start leaves the task started after it and the older ones"
  (setup
    (app "tests/spec/task_trap.roc")
    (hosts web))
  (steps
    (click (css "#never"))
    (click (css "#older"))
    (only web (host expect running 2))
    (click (css "#burst"))
    (expect-task-error "task: a2 crashed")
    (only web (host expect running 3))
    (click (css "#go2"))
    (expect-text (css "#log") "b2 woke,older woke")
    (advance 10)
    (expect-text (css "#log") "b2 woke,older woke,b2 joined 7,older joined 7")
    (only web (host expect running 1))
    ; A task after it all runs and joins as before.
    (click (css "#later"))
    (advance 10)
    (expect-text (css "#log") "b2 woke,older woke,b2 joined 7,older joined 7,later joined 7")
    (only web (host expect running 1))
    (expect-no-task-errors)
    (expect-law)))
