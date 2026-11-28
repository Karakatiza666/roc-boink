; Upstream's quit.scm: quitting while jobs run stops them through teardown: the spec ends with
; a drawing under way, and the app must still end normally (`boink_engine_deinit` stops every
; worker; nothing a worker answers afterwards is delivered).
(test "workers: quit"
  (setup
    (app "examples/macos/workers_tpl/app.roc" macos))
  (steps
    (only macos (worker-pool 1))
    (select-option (css "segmented" :nth 1) "Fast")
    (click (role button :name "Zoom In"))
    (only macos (await-work))
    (click (role button :name "Zoom In"))
    (only macos (await-work))
    (select-option (css "segmented" :nth 1) "Extreme")
    (click (role button :name "Draw"))
    (only macos (expect-workers :limit 1 :live 1 :running 1 :queued 7 :answered 16))))
