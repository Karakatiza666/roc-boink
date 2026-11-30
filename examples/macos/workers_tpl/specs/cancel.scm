; Upstream's cancel.scm (roc-native-macos examples/workers/tests/specs): cancelling a drawing
; stops its jobs: the running one is stopped with its worker, the queued ones never start.
; The jobs run on real threads; their answers come in only at `await-work` (the test build
; never wakes the main thread by itself), so the counts after each step are the same in every
; run. Upstream ends on an `expect-dump` of the laid-out window; here the checks are the
; app's own texts (decision O5).
(test "workers: cancel"
  (setup
    (app "examples/macos/workers_tpl/app.roc" macos))
  (steps
    (only macos (worker-pool 1))
    (select-option (css "segmented" :nth 1) "Fast")
    (click (role button :name "Zoom In"))
    (only macos (await-work))
    (click (role button :name "Zoom In"))
    (only macos (await-work))
    (only macos (expect-workers :answered 16 :running 0))
    (expect-visible (text "Drawn: 8 bands."))
    (select-option (css "segmented" :nth 1) "Extreme")
    (click (role button :name "Draw"))
    (only macos (expect-workers :limit 1 :live 1 :running 1 :queued 7 :answered 16))
    (expect-visible (text "Drawing 8 bands…"))
    (expect-disabled (role button :name "Cancel") false)
    (click (role button :name "Cancel"))
    (only macos (await-work))
    (only macos (expect-workers :limit 1 :live 0 :running 0 :queued 0 :answered 16 :stopped 1 :lost 0 :timed-out 0 :dropped 0))
    (expect-visible (text "Cancelled."))
    (expect-disabled (role button :name "Cancel") true)
    (expect-law)))
