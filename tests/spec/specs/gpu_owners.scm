; The shared GPU spec list (docs/design/gpu-worker-design.md 9.1), the owners: a `Task` buffer is
; freed when its task is canceled (another task then gets `Invalid` for it), a dispatch is canceled
; while it runs (its task writes nothing more), and the device works after it. A line that comes
; after a GPU wait is checked with a bounded `until`.
(test "GPU owners: a canceled task frees its buffers; a cancel during a dispatch"
  (setup
    (app "tests/spec/gpu.roc")
    (app "tests/spec/gpu_dvui/app.roc" dvui)
    (hosts web blitz dvui))
  (steps
    (only dvui (host sim))
    (click (css "#hold"))
    (only dvui (await-work))
    (expect-text (css "#log") "holding")
    (click (css "#stop"))
    (click (css "#probe"))
    (until 20000 (expect-text (css "#log") "holding | the task buffer is freed"))
    (click (css "#long"))
    (expect-text (css "#log") "holding | the task buffer is freed | long started")
    (click (css "#stop-long"))
    (click (css "#after"))
    (until 20000 (expect-text (css "#log") "holding | the task buffer is freed | long started | long canceled | after the cancel: 10,12"))
    (expect-law)))
