; The command list spec (CMDS 3.2 to 3.4 and 9.1, the task lists of kind 136, and kind 137) on
; tests/spec/gpu.roc: list order (100 dispatches), DispatchGrid, DispatchGroups windows (an
; offset not a multiple of 256, a size not a multiple of the stride, a window past the end, size 0
; to the end), the usage rule (r and rw of one buffer; two rw windows), the WriteBuffer order,
; CopyBuffer (a copy into the same buffer is refused), ClearBuffer, ReadBuffer at its place with
; its tag and stamp, all or nothing, the long form, `Gpu.limits!`, and an indirect draw (not on a
; host yet). A bad list answers with the index of its first bad record; the text after it is the
; host's. Every host with a GPU path runs it: the web (zig build spec-web-gpu) and
; Blitz (zig build spec-blitz).
(test "GPU commands: the records of a command list, its checks and its order"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web blitz))
  (steps
    (click (css "#commands"))
    (until 10000 (expect-text (css "#log") "order 100; grid ok; windows 10,20,30,40; offset invalid command 0; stride invalid command 0; past end invalid command 0; to the end 40; r and rw invalid command 0; two rw 5,6; write order 6,3,3,3; copy 1,2,3,4; one buffer invalid command 0; clear 9,9,0,0,0,0,9,9; clear to end 9,9,9,9,0,0,0,0; reads 5:4294967298:1,2 6:7:2,4; all or nothing invalid command 1, kept 1; long form 3,3; limits ok; render unsupported command 0"))
    (expect-law)))
