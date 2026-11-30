; Upstream's policies.scm: a cancelled slow job (`on_cancel: Finish`) runs to its end and its
; answer is dropped; a timed job past its timeout is stopped and answered Timeout. The timeout
; counts on the fake clock here (`advance 300`), where upstream waits real time in
; `await-work` (deviation W6: no wall-clock timing in runner checks). An answer comes in only
; at `await-work`, so the timed job is still running when the clock passes its deadline, in
; every run.
(test "workers: policies"
  (setup
    (app "examples/macos/workers_tpl/app.roc" macos))
  (steps
    (only macos (worker-pool 2))
    (select-option (css "segmented" :nth 0) "Lab")
    (click (role button :name "Slow job"))
    (expect-visible (text "Running…"))
    (click (role button :name "Cancel"))
    (only macos (expect-workers :running 1 :answered 0))
    (click (role button :name "Timed job"))
    (advance 300)
    (only macos (await-work))
    (only macos (expect-workers :limit 2 :running 0 :queued 0 :started 2 :answered 0 :lost 0 :stopped 1 :timed-out 1 :dropped 1))
    (expect-visible (text "Cancelled; the job finishes and its answer is dropped."))
    (expect-visible (text "No answer: timed out"))
    (expect-law)))
