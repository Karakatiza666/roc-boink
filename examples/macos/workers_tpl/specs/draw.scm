; Upstream's draw.scm: eight bands, each a job on the one worker thread, drawn in order.
(test "workers: draw"
  (setup
    (app "examples/macos/workers_tpl/app.roc" macos))
  (steps
    (only macos (worker-pool 1))
    (select-option (css "segmented" :nth 1) "Fast")
    (click (role button :name "Draw"))
    (only macos (await-work))
    (only macos (expect-workers :limit 1 :live 1 :running 0 :queued 0 :started 1 :answered 8 :lost 0 :stopped 0 :timed-out 0 :dropped 0))
    (expect-visible (text "Drawn: 8 bands."))
    (expect-disabled (role button :name "Cancel") true)
    (expect-law)))
