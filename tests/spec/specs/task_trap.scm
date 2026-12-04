; TW1: a trap in one task ends that task only (tests/spec/task_trap.roc). Two tasks wait in
; `when!`, the one that crashes first; one update wakes both, so the second resumes in the same
; job queue as the crash, before JS ends the crashed task (`task_abort` runs in a later promise
; job). The second writes, then joins a child that sleeps on the test clock.
(test "Task trap: a crash in a woken task leaves the task woken after it"
  (setup
    (app "tests/spec/task_trap.roc")
    (hosts web))
  (steps
    (click (css "#park"))
    (only web (host expect running 2))
    (click (css "#go"))
    (expect-task-error "task: a crashed")
    (expect-text (css "#log") "b woke")
    (advance 10)
    (expect-text (css "#log") "b woke,b joined 7")
    (only web (host expect running 0))
    (expect-no-task-errors)
    (expect-law)))
