; The atomics spec (CMDS 6.3, P11) on tests/spec/gpu.roc, in command lists: a histogram with
; atomicAdd over 4096 keys, an exclusive scan in workgroup memory with workgroupBarrier, an append
; through an atomic counter (the count and the sum of the items), the histogram with its bins in a
; window at offset 256 (the words before it stay 0), and atomicStore, atomicMax, atomicLoad and
; atomicCompareExchangeWeak once each. Every host with a GPU path runs it: the web (zig build
; spec-web-gpu), Blitz (zig build spec-blitz) and DVUI (zig build -Dgpu spec-dvui-gpu).
(test "GPU atomics: atomic and workgroup kernels give the CPU result"
  (setup
    (app "tests/spec/gpu.roc")
    (app "tests/spec/gpu_atomics_dvui.roc" dvui)
    (hosts web blitz dvui))
  (steps
    (only dvui (host sim))
    (click (css "#atomics"))
    (until 10000 (expect-text (css "#log") "histogram ok; scan ok; append ok; window ok; ops 9,1,7"))
    (expect-law)))
