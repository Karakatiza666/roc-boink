; A list is checked after the wait for its place: a handle freed during the wait is `Invalid`.
; The GPU's "work done" answer is held (tests/spec/gpu/www/test-page.html), on Blitz by the spec
; host (`host gpu-hold`).
(test "GPU send: a list is checked after the wait for its place"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web blitz))
  (steps
    (only web (host page-script hold-gpu))
    (only blitz (host gpu-hold))
    (click (css "#freed"))
    (until 10000 (expect-text (css "#log") "first sent"))
    (click (css "#free"))
    (until 10000 (expect-text (css "#log") "first sent | freed"))
    (only web (host page-script release-gpu))
    (only blitz (host gpu-release))
    (until 10000 (expect-text (css "#log") "first sent | freed | second invalid command 0"))
    (expect-law)))
