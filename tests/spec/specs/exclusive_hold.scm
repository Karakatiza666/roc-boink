; ST10: a hold belongs to its task (tests/spec/exclusive.roc). One task takes "k" and keeps it; a second
; task waits for "k" and gets nothing while the first holds. Canceling the first (`ctx.cancel!`) ends it
; with its hold: the host frees the lock, and the second task, which is still waiting, gets it. The native
; runner runs a task to its end at once, so this spec has no native run.
(test "exclusive!: a canceled holder gives the lock to the next waiter"
  (setup
    (app "tests/spec/exclusive.roc")
    (app "tests/dvui/apps/spec_exclusive.roc" dvui)
    (seed 1)
    (hosts web blitz dvui))
  (steps
    (click (css "#hold"))
    (expect-text (css "#log") "holding")
    (only web (host expect locks "k"))
    (click (css "#wait"))
    (advance 200)
    (expect-text (css "#log") "holding")
    (click (css "#release"))
    (advance 200)
    (expect-text (css "#log") "holding,got")
    (expect-law)))
