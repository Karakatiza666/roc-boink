; service_fork.scm (tests/spec/service_fork/Fan.roc, docs/design/perf/worker-fork-join.md 13: F4,
; F8, F9) with a pool of one lane, on the native hosts: the service threads run most chunks
; themselves (they help), and the answers are the same bytes as with 4 lanes. No chunk, result or
; job answer is copied (`fork-copies`, `job-copies`). The close is `#close-one`, a shorter long
; fork than `#close`: one lane runs all its chunks. The web pool size is not a spec step
; (`globalThis.BOINK_WORKERS`: tests/e2e/fork_web.mjs).
(test "service fork: phases, no chunks, one chunk, a new stamp, shared bytes, a crash, a close, pool 1"
  (setup
    (app "tests/spec/service_fork/app.roc")
    (app "tests/spec/service_fork/app_dvui.roc" dvui)
    (app "tests/spec/service_fork/app_macos.roc" macos)
    (seed 1)
    (hosts macos dvui blitz))
  (steps
    (only macos dvui blitz (worker-pool 1))
    (click (css "#fork"))
    (only macos dvui blitz
      (await-work)
      (expect-text (css "#log") "fork: 24:656346208 zero 1:1108 40:737167123 poke:16/16 4:206556838 lost: boom in a chunk refused same echo 123")
      (host expect fork-copies 0)
      (host expect job-copies 0))
    (click (css "#close-one"))
    (only macos dvui blitz
      (await-work)
      (expect-text (css "#log") "fork: 24:656346208 zero 1:1108 40:737167123 poke:16/16 4:206556838 lost: boom in a chunk refused same echo 123, close: 8:505138935 refused 24:656346208 same"))
    (expect-law)))
