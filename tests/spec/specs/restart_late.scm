; KT6: what the old instance owned goes with it. Its reply (serve.mjs answers /after/300 in
; 300 ms of real time) and its task's wait (1000 ms on the test clock) come after the restart
; and reach nothing. The old instance held count 2: an update of it would check its view
; against the page, which holds the new instance's count 0 (the render law).
(test "Restart: a late reply and a task of the old instance reach nothing"
  (setup
    (app "tests/spec/restart.roc")
    (hosts web))
  (steps
    (click (css "#inc"))
    (click (css "#inc"))
    (click (css "#late"))
    (expect-text (css "#count") "2")
    (click (css "#crash"))
    (expect-text (css "#count") "0")
    (only web (host expect restarts 1))
    (advance 1000)
    (wait 600)
    (expect-law)
    (expect-text (css "#count") "0")
    (expect-no-task-errors)))
