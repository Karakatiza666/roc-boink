; A waiter that is canceled while it polls for the lock never takes it: after the holder is gone
; the log has no "got" and the lock is free (the releases job reads the flock from outside).
(test "Sync: exclusive, a canceled waiter takes nothing"
  (setup
    (app "examples/macos/sync_tpl/app.roc" macos))
  (steps
    (click (role button :name "Hold"))
    (expect-visible (text "log: holding"))
    (click (role button :name "Wait"))
    (advance 200)
    (click (role button :name "Stop waiting"))
    (advance 200)
    (click (role button :name "Release"))
    (advance 200)
    (expect-visible (text "log: holding"))
    (click (role button :name "Section"))
    (expect-visible (text "log: holding,held,nested: failed exclusive: already held by this task,again: ok"))
    (expect-law)))
