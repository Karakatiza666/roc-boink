; KT6, K5: a trap in a task ends that task only (TW1); the instance goes on, with no restart.
(test "Restart: a trap in a task does not restart the instance"
  (setup
    (app "tests/spec/restart.roc")
    (hosts web))
  (steps
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (click (css "#task"))
    (expect-task-error "task: a task crashed")
    (only web (host expect restarts 0))
    (click (css "#inc"))
    (expect-text (css "#count") "2")
    (expect-law)))
