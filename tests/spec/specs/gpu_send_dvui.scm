; `Gpu.send!` (kind 136 with `ahead`) and `Gpu.wait!` (kind 138) on the GPU service of the Zig
; hosts (hostlib/gpu), on tests/spec/gpu_send_dvui.roc: 20 sends with `ahead` 3 and the sum of the
; last wait; `read!` and `dispatch!` after a send see its result; waits out of order; a stale
; handle is the error of `send!` and the lists around it run; an error that only the GPU library
; finds is the error of `wait!`; a second wait is `Invalid`. Then a task ends with two lists in
; flight, one on its `Task` buffers: both run to their end, and another task works after it.
; A cancel while a send waits for its place needs a held GPU, which the simulation cannot give
; (its `until` lets every GPU answer in first): hostlib/gpu/gpu_test.zig has it. DVUI only (zig
; build -Dgpu spec-dvui-gpu); the web and Blitz have tests/spec/specs/gpu_send.scm.
(test "GPU send on DVUI: tickets, ahead, waits, errors, lists in flight at the end of a task"
  (setup
    (app "tests/spec/gpu_send_dvui.roc" dvui)
    (hosts dvui))
  (steps
    (only dvui (host sim))
    (click (css "#send"))
    (until 20000 (expect-text (css "#log") "sum 0:20; exact yes; in order 7,28; out of order 3:12 1:10 2:11; stale invalid command 0, around 0:2; library invalid; second wait invalid"))
    (click (css "#leave"))
    (until 20000 (expect-text (css "#log") "sum 0:20; exact yes; in order 7,28; out of order 3:12 1:10 2:11; stale invalid command 0, around 0:2; library invalid; second wait invalid | left"))
    (click (css "#count"))
    (until 20000 (expect-text (css "#log") "sum 0:20; exact yes; in order 7,28; out of order 3:12 1:10 2:11; stale invalid command 0, around 0:2; library invalid; second wait invalid | left | count 1"))
    (expect-law)))
