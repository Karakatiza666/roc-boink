; `ahead` counts the unfinished lists of the calling task. The GPU's "work done" answer is held
; (tests/spec/gpu/www/test-page.html). Web only.
(test "GPU send: a send waits for its place among the lists of its own task"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web))
  (steps
    (only web (host page-script hold-gpu))
    (click (css "#queue"))
    (until 10000 (expect-text (css "#log") "sent 3"))
    (advance 1000)
    (expect-text (css "#log") "sent 3")
    (click (css "#other"))
    (until 10000 (expect-text (css "#log") "sent 3 | other sent"))
    (only web (host page-script release-gpu))
    (until 10000 (expect-text (css "#log") "sent 3 | other sent | sent 4 | waited"))
    (expect-law)))
