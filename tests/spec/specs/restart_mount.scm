; KT6: a trap in the first mount of a restart counts as a trap. After `(navigate "/boom")` the URL
; holds "boom", so every mount traps (tests/spec/restart.roc, `init!`): the handler's trap, then the
; mounts of restarts 1 to 3, then onFatal once. It never loops.
(test "Restart: a trap in a restart's mount takes the next restart, then onFatal"
  (setup
    (app "tests/spec/restart.roc")
    (hosts web))
  (steps
    (navigate "/boom")
    (click (css "#crash"))
    (only web (until 5000 (host expect fatal "trap")))
    (only web (host expect restarts 3))))
