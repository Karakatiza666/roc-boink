; Upstream's crash.scm: a crash loses one job; the worker goes on with later jobs, and the
; app with it.
(test "workers: crash"
  (setup
    (app "examples/macos/workers_tpl/app.roc" macos))
  (steps
    (only macos (worker-pool 1))
    (select-option (css "segmented" :nth 0) "Lab")
    (click (role button :name "Crash a job"))
    (only macos (await-work))
    (only macos (expect-workers :lost 1 :answered 0))
    (expect-visible (text "No answer: lost (crashed: the crash task crashed on job 1, as it always does)"))
    (click (role button :name "Run 24 jobs"))
    (only macos (await-work))
    (only macos (expect-workers :limit 1 :running 0 :queued 0 :answered 24 :lost 1 :stopped 0 :timed-out 0 :dropped 0))
    (expect-visible (text "24 of 24 answered, total 13549840112"))
    (expect-law)))
