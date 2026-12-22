; `core.Worker` (tests/spec/worker/app.roc): the timeout, the cancel and a canceled task, on the test clock.
(test "worker: a timeout, a cancel, and the pool works after both"
  (setup
    (app "tests/spec/worker/app.roc")
    (seed 1)
    (hosts web))
  (steps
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
    (expect-text (css "#log") "spin: timed out, cancel: canceled, sum: 499999500000")
    (expect-law)))
