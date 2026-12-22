; `core.Worker` (tests/spec/worker/app.roc, design 7 and spike S1 of 10.2). The web host runs a job on
; a dedicated worker with its own wasm instance (platforms/web/www/jobs.js). The timeout and the sleep
; are on the test clock. Other hosts join when they get `roc_job` (rows GPU4, GPU5, GPU8).
(test "worker: a job, a queue, a name that main lacks, a crash"
  (setup
    (app "tests/spec/worker/app.roc")
    (seed 1)
    (hosts web))
  (steps
    (click (css "#sum"))
    (expect-text (css "#log") "sum: 499999500000")
    (click (css "#missing"))
    (expect-text (css "#log") "sum: 499999500000, missing: lost: no job missing")
    (click (css "#boom"))
    (expect-text (css "#log") "sum: 499999500000, missing: lost: no job missing, boom: lost: boom in a job")
    (click (css "#many"))
    (expect-text (css "#log") "sum: 499999500000, missing: lost: no job missing, boom: lost: boom in a job, many: 45, many: 190, many: 435, many: 780, many: 1225, many: 1770")
    (expect-law)))
