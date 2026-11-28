; A job that never allocates cannot be stopped (deviation W10 in platforms/macos/UPSTREAM.md):
; canceled, it runs on out of the pool, and its thread counts toward the limit until it ends.
; Five spins canceled on a pool of 2 start 2 threads, not 5: the later ones wait in the queue.
; A thread that ended says so with a reply, which a test build takes only at `await-work`, so
; the counts before it are the same in every run, however long a spin takes. At
; `await-work` the first stopped thread ends, the queued spin starts on a third thread and
; is answered.
(test "workers: a job that never allocates"
  (setup
    (app "examples/macos/worker_limits_tpl/app.roc" macos))
  (steps
    (only macos (worker-pool 2))
    (click (role button :name "Spin"))
    (click (role button :name "Cancel"))
    (click (role button :name "Spin"))
    (click (role button :name "Cancel"))
    (click (role button :name "Spin"))
    (only macos (expect-workers :limit 2 :live 0 :running 0 :queued 1 :started 2 :stopped 2))
    (click (role button :name "Cancel"))
    (click (role button :name "Spin"))
    (click (role button :name "Cancel"))
    (click (role button :name "Spin"))
    (only macos (expect-workers :limit 2 :live 0 :running 0 :queued 1 :started 2 :stopped 2 :answered 0))
    (expect-visible (text "Spinning…"))
    (only macos (await-work))
    (only macos (expect-workers :limit 2 :live 1 :running 0 :queued 0 :started 3 :answered 1 :stopped 2 :lost 0))
    (expect-law)))
