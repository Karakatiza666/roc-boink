; ST10: `io.exclusive!` on the macOS platform (the lock table of platforms/macos/engine/tasks.zig; a
; test host holds names only, the flock files of a release host are checked by the releases job,
; scripts/macos-release.sh sync). Section: a nested take fails at once and a released lock is free
; again. Hold and Wait: a canceled holder gives the lock to the waiter.
(test "Sync: exclusive, a nested take, a released lock, a canceled holder"
  (setup
    (app "examples/macos/sync_tpl/app.roc" macos))
  (steps
    (click (role button :name "Section"))
    (expect-visible (text "log: held,nested: failed exclusive: already held by this task,again: ok"))
    (click (role button :name "Hold"))
    (expect-visible (text "log: held,nested: failed exclusive: already held by this task,again: ok,holding"))
    (click (role button :name "Wait"))
    (advance 200)
    (expect-visible (text "log: held,nested: failed exclusive: already held by this task,again: ok,holding"))
    (click (role button :name "Release"))
    (advance 200)
    (expect-visible (text "log: held,nested: failed exclusive: already held by this task,again: ok,holding,got"))
    (expect-law)))
