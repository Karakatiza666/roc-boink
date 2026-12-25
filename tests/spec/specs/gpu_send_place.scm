; `ahead` counts the unfinished lists of the calling task. The GPU's "work done" answer is held
; (tests/spec/gpu/www/test-page.html), on Blitz by the spec
; host (`host gpu-hold`).
(test "GPU send: a send waits for its place among the lists of its own task"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web blitz))
  (steps
    (only web (host page-script hold-gpu))
    (only blitz (host gpu-hold))
    (click (css "#queue"))
    (until 10000 (expect-text (css "#log") "sent 3"))
    (advance 1000)
    (expect-text (css "#log") "sent 3")
    (click (css "#other"))
    (until 10000 (expect-text (css "#log") "sent 3 | other sent"))
    (only web (host page-script release-gpu))
    (only blitz (host gpu-release))
    (until 10000 (expect-text (css "#log") "sent 3 | other sent | sent 4 | waited"))
    (expect-law)))
