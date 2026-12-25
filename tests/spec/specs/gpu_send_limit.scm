; `Gpu.wait!` of a list that was dropped: a task keeps at most 64 ended lists. Web only so far.
(test "GPU send: at most 64 ended lists are kept"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web))
  (steps
    (click (css "#limit"))
    (until 20000 (expect-text (css "#log") "with a read 0:0:1; with none invalid"))
    (expect-law)))
