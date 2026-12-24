; `core.Worker` services (tests/spec/service/app.roc): a state kept between messages on a worker of
; its own, answers in order, a refusal after close, two services of one name, a crash, a failed
; start and a name that `main` lacks. The web host keeps one wasm instance per service in a
; dedicated worker (platforms/web/www/jobs.js); the messages go by the test path, kind 152. The
; Blitz host has no services yet: kind 150 answers `Unsupported` (service.blitz.verdict). The
; answers come from another thread, so each check is a bounded `until`.
(test "service: a kept state, order, close, two services, a crash, a failed start"
  (setup
    (app "tests/spec/service/app.roc")
    (seed 1)
    (hosts web blitz))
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
      (until 20000 (expect-text (css "#log") "count: 5 8 8 refused, two: 1 11 2 12, boom: 1 lost: boom in a service refused, missing: lost: no service missing, picky: lost: no start bytes")))
    (only blitz
      (advance 100)
      (expect-text (css "#log") "count: unsupported: not on blitz"))
    (expect-law)))
