; Streams and file folds of `core.Worker` (tests/spec/worker_stream/Streams.roc): items, progress
; and several items in one answer; a canceled stream closes its service; a fold over a picked
; file. The web runs each service in a dedicated worker, so its checks wait in bounded `until`s;
; the macOS test host takes the answers at `await-work`.
(test "worker streams: items, progress, a cancel closes the service, a file fold"
  (setup
    (app "tests/spec/worker_stream/app.roc")
    (app "tests/spec/worker_stream/app_macos.roc" macos)
    (seed 1)
    (file "notes.txt" "text/plain" "one\ntwo\nthree\n")
    (hosts web macos))
  (steps
    (click (css "#words"))
    (only web (until 20000 (expect-text (css "#log") "3, 1/5, 5, 4, 5, 6, end")))
    (only macos
      (await-work)
      (expect-text (css "#log") "3, 1/5, 5, 4, 5, 6, end")
      (expect-host "worker close"))
    (only web (host expect service-stats services 0))
    (click (css "#forever"))
    (only web
      (until 20000 (expect-text (css "#log") "3, 1/5, 5, 4, 5, 6, end, item 0"))
      (host expect service-stats services 1))
    (only macos
      (await-work)
      (expect-text (css "#log") "3, 1/5, 5, 4, 5, 6, end, item 0"))
    (click (css "#stop"))
    (only web (until 20000 (host expect service-stats services 0)))
    (only macos (expect-host "worker close"))
    (files (css "#file") "notes.txt")
    (only web (until 20000 (expect-text (css "#log") "3, 1/5, 5, 4, 5, 6, end, item 0, 14 bytes, 3 lines, 1 pieces")))
    (only macos
      (await-work)
      (expect-text (css "#log") "3, 1/5, 5, 4, 5, 6, end, item 0, 14 bytes, 3 lines, 1 pieces")
      (expect-host "worker close"))
    (expect-law)))
