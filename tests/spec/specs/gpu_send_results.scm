; `Gpu.send!` and `Gpu.wait!` (kinds 136 and 138) on tests/spec/gpu.roc: order, waits in any
; order, `busy_ns`, and the errors of each call.
(test "GPU send: sent lists run in order, are waited for in any order, and give their errors"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web blitz))
  (steps
    (click (css "#results"))
    (until 20000 (expect-text (css "#log") "sum 20, gpu time, timestamps yes; read 21; dispatch 23; waits 3:30:9, 1:10:7, 2:20:8; again invalid; unknown invalid; stale invalid command 1, around 25; unfit sent, wait invalid"))
    (expect-law)))
