; `Gpu.submit!` (kind 136) of a list with no `read_buffer` waits for the GPU, on tests/spec/gpu.roc.
; The page scripts hold the GPU's "work done" answer (tests/spec/gpu/www/test-page.html), so the
; call must not return before the release. Web only so far: the other hosts have no such hold.
(test "GPU send: a submit with no read waits for the GPU"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web))
  (steps
    (only web (host page-script hold-gpu))
    (click (css "#send"))
    (until 10000 (expect-text (css "#log") "sending"))
    (advance 1000)
    (expect-text (css "#log") "sending")
    (only web (host page-script release-gpu))
    (until 10000 (expect-text (css "#log") "sending | waited"))
    (expect-law)))
