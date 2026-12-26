; `Gpu.submit!` (kind 136) of a list with no `read_buffer` waits for the GPU, on tests/spec/gpu.roc.
; The page scripts hold the GPU's "work done" answer (tests/spec/gpu/www/test-page.html), so the
; call must not return before the release. The Blitz spec host holds the end of a list (`host gpu-hold`). Web and Blitz.
(test "GPU send: a submit with no read waits for the GPU"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web blitz))
  (steps
    (only web (host page-script hold-gpu))
    (only blitz (host gpu-hold))
    (click (css "#send"))
    (until 10000 (expect-text (css "#log") "sending"))
    (advance 1000)
    (expect-text (css "#log") "sending")
    (only web (host page-script release-gpu))
    (only blitz (host gpu-release))
    (until 10000 (expect-text (css "#log") "sending | waited"))
    (expect-law)))
