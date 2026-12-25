; A task canceled in a `send!` that waits for its place sends nothing. The GPU's "work done"
; answer is held (tests/spec/gpu/www/test-page.html), on Blitz by the spec
; host (`host gpu-hold`).
(test "GPU send: a canceled send sends nothing"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web blitz))
  (steps
    (only web (host page-script hold-gpu))
    (only blitz (host gpu-hold))
    (click (css "#pair"))
    (until 10000 (expect-text (css "#log") "first sent"))
    (click (css "#stop-pair"))
    (only web (host page-script release-gpu))
    (only blitz (host gpu-release))
    (advance 1000)
    (click (css "#count"))
    (until 10000 (expect-text (css "#log") "first sent | count 1"))
    (click (css "#after"))
    (until 10000 (expect-text (css "#log") "first sent | count 1 | after the cancel: 10,12"))
    (expect-law)))
