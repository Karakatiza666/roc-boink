; `core.Worker` (tests/spec/worker/app.roc): the timeout, the cancel and a canceled task, on the test clock.
; Each `spin` never ends and never allocates. On macOS, DVUI and Blitz (app_macos.roc, app_dvui.roc, app.roc) a pool of two threads takes the
; last `sum` only when the two stopped threads have ended (the `latest` job never starts): a stop
; leaves a pure loop, and `await-work` waits for both.
(test "worker: a timeout, a cancel, and the pool works after both"
  (setup
    (app "tests/spec/worker/app.roc")
    (app "tests/spec/worker/app_macos.roc" macos)
    (app "tests/spec/worker/app_dvui.roc" dvui)
    (seed 1)
    (hosts web macos dvui blitz))
  (steps
    (only macos dvui blitz (worker-pool 2))
    (click (css "#timeout"))
    (expect-text (css "#log") "")
    (advance 1000)
    (expect-text (css "#log") "spin: timed out")
    (click (css "#cancel"))
    (advance 100)
    (expect-text (css "#log") "spin: timed out, cancel: canceled")
    (click (css "#latest"))
    (click (css "#stop"))
    (click (css "#sum"))
    (only macos dvui blitz (await-work))
    (expect-text (css "#log") "spin: timed out, cancel: canceled, sum: 499999500000")
    (expect-law)))
