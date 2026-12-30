; The memory of `core.Worker` on the hosts of hostlib/jobs (tests/spec/worker_memory/app.roc): a job
; and a service past their `memory_mib` are lost with "memory limit"; a job under its limit, 100
; jobs that crash with 1 MiB each and a job stopped at its timeout leave no heap
; (`job-heaps`, `job-heap-bytes`). The web and Blitz do not read `memory_mib`.
(test "worker memory: past the limit a job and a service are lost, and no heap stays"
  (setup
    (app "tests/spec/worker_memory/app.roc" macos)
    (seed 1)
    (hosts macos))
  (steps
    (only macos
      (worker-pool 2)
      (click (css "#grow"))
      (await-work)
      (expect-text (css "#log") "grow 64 in 8: lost: memory limit, grow 16 in 32: 16777216")
      (host expect job-heaps 0)
      (host expect job-heap-bytes 0)
      (click (css "#hoard"))
      (await-work)
      (expect-text (css "#log") "grow 64 in 8: lost: memory limit, grow 16 in 32: 16777216, hoard: lost: memory limit")
      (host expect job-heaps 0)
      (click (css "#crash"))
      (await-work)
      (expect-text (css "#log") "grow 64 in 8: lost: memory limit, grow 16 in 32: 16777216, hoard: lost: memory limit, crash: 100 lost")
      (click (css "#timeout"))
      (advance 1000)
      (await-work)
      (expect-text (css "#log") "grow 64 in 8: lost: memory limit, grow 16 in 32: 16777216, hoard: lost: memory limit, crash: 100 lost, churn: timed out")
      (host expect job-heaps 0)
      (host expect job-heap-bytes 0))
    (expect-law)))
