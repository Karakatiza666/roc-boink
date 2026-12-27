; A forking service (tests/spec/service_fork/Fan.roc, docs/design/perf/worker-fork-join.md 13: F4,
; F8, F9) with a pool of 4 lanes on the native hosts: two phases with many chunks, no chunks, one
; chunk, a new stamp, a kernel that writes into its shared bytes (each chunk still sees the bytes
; of the step), a crash in a chunk, the answers of `Worker.run_turn` (the sequential path), a job
; whose answer moves, and a close while a long fork runs. service_fork_one.scm runs the same with
; one lane. On the native hosts no chunk, result or job answer is copied (`fork-copies`,
; `job-copies`). The web host runs the chunks on kept lane instances and in the service worker;
; its answers come from other threads, so each web check is a bounded `until`.
(test "service fork: phases, no chunks, one chunk, a new stamp, shared bytes, a crash, a close, pool 4"
  (setup
    (app "tests/spec/service_fork/app.roc")
    (app "tests/spec/service_fork/app_dvui.roc" dvui)
    (app "tests/spec/service_fork/app_macos.roc" macos)
    (seed 1)
    (hosts web macos dvui blitz))
  (steps
    (only macos dvui blitz (worker-pool 4))
    (click (css "#fork"))
    (only web (until 30000 (expect-text (css "#log") "fork: 24:656346208 zero 1:1108 40:737167123 poke:16/16 4:206556838 lost: boom in a chunk refused same echo 123")))
    (only macos dvui blitz
      (await-work)
      (expect-text (css "#log") "fork: 24:656346208 zero 1:1108 40:737167123 poke:16/16 4:206556838 lost: boom in a chunk refused same echo 123")
      (host expect fork-copies 0)
      (host expect job-copies 0))
    (click (css "#close"))
    (only web (until 30000 (expect-text (css "#log") "fork: 24:656346208 zero 1:1108 40:737167123 poke:16/16 4:206556838 lost: boom in a chunk refused same echo 123, close: 8:505138935 refused 24:656346208 same")))
    (only macos dvui blitz
      (await-work)
      (expect-text (css "#log") "fork: 24:656346208 zero 1:1108 40:737167123 poke:16/16 4:206556838 lost: boom in a chunk refused same echo 123, close: 8:505138935 refused 24:656346208 same"))
    (expect-law)))
