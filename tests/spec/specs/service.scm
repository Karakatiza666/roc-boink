; `core.Worker` services (tests/spec/service/app.roc): a state kept between messages on a worker of
; its own, answers in order, a refusal after close, two services of one name, a crash, a failed
; start, a name that `main` lacks, and a service whose steps fork (Forks.roc: two phases, no
; chunks, a crash in a chunk, the answers of `Worker.run_turn`). The web host keeps one wasm
; instance per service in a dedicated worker (platforms/web/www/jobs.js); the messages go with
; `Worker.call!`, kind 152. The
; answers come from another thread, so each web check is a bounded `until`. The DVUI, macOS and
; Blitz hosts keep a thread per service (hostlib/jobs, the Blitz `jobs.rs`); their answers come
; in at `await-work`.
(test "service: a kept state, order, close, two services, a crash, a failed start, a fork"
  (setup
    (app "tests/spec/service/app.roc")
    (app "tests/spec/service/app_dvui.roc" dvui)
    (app "tests/spec/service/app_macos.roc" macos)
    (seed 1)
    (hosts web macos dvui blitz))
  (steps
    (click (css "#count"))
    (only web
      (until 20000 (expect-text (css "#log") "count: 5 8 8 refused"))
      (click (css "#two"))
      (until 20000 (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12"))
      (click (css "#boom"))
      (until 20000 (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12, boom: 1 lost: boom in a service refused"))
      (click (css "#missing"))
      (until 20000 (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12, boom: 1 lost: boom in a service refused, missing: lost: no service missing"))
      (click (css "#picky"))
      (until 20000 (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12, boom: 1 lost: boom in a service refused, missing: lost: no service missing, picky: lost: no start bytes"))
      (click (css "#fork"))
      (until 20000 (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12, boom: 1 lost: boom in a service refused, missing: lost: no service missing, picky: lost: no start bytes, fork: 6 8 10 zero 12 lost: boom in a chunk refused same")))
    (only macos dvui blitz
      (await-work)
      (expect-text (css "#log") "count: 5 8 8 refused")
      (click (css "#two"))
      (await-work)
      (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12")
      (click (css "#boom"))
      (await-work)
      (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12, boom: 1 lost: boom in a service refused")
      (click (css "#missing"))
      (await-work)
      (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12, boom: 1 lost: boom in a service refused, missing: lost: no service missing")
      (click (css "#picky"))
      (await-work)
      (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12, boom: 1 lost: boom in a service refused, missing: lost: no service missing, picky: lost: no start bytes")
      (click (css "#fork"))
      (await-work)
      (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12, boom: 1 lost: boom in a service refused, missing: lost: no service missing, picky: lost: no start bytes, fork: 6 8 10 zero 12 lost: boom in a chunk refused same"))
    (expect-law)))
