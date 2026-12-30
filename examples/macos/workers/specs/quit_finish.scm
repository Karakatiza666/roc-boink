; A quit waits for a job with `on_quit: Finish` (`pf.Worker`): the app ends when the job does,
; also when the job was canceled and finishes under `on_cancel: Finish`. An answer comes in only
; at `await-work`, so the job is not done at the quit in every run.
(test "workers: quit waits for Finish work"
  (setup
    (app "examples/macos/workers/app.roc" macos))
  (steps
    (only macos (worker-pool 1))
    (select-option (css "segmented" :nth 0) "Lab")
    (click (role button :name "Slow job"))
    (click (role button :name "Cancel"))
    (host-event "quit" "")
    (only macos (expect-quit waiting))
    (only macos (expect-workers :running 1 :dropped 0))
    (only macos (await-work))
    (only macos (expect-workers :running 0 :dropped 1))
    (only macos (expect-quit done))))
