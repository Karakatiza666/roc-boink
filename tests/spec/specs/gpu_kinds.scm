; The shared GPU spec list (docs/design/gpu-worker-design.md 9.1), the kinds: open, upload and
; read, write, a doubling kernel, a grid of 3 by 4 by 2, a stride mismatch, a bad WGSL source and a
; stale handle (each `Invalid`), and the render kinds 132 (sampler) and 133 (Target surface): made on
; the web, `Unsupported` on a host with no render path. Every host with
; a GPU path runs it (tests/spec/gpu.roc): the web on WebGPU (zig build spec-web-gpu), Blitz in
; spec-blitz. The line comes after GPU waits, so the check is a bounded `until`.
(test "GPU kinds: round trips, kernels, Invalid answers, the render kinds 132 and 133"
  (setup
    (app "tests/spec/gpu.roc")
    (app "tests/spec/gpu_dvui/app.roc" dvui)
    (hosts web blitz dvui))
  (steps
    (only dvui (host sim))
    (click (css "#kinds"))
    (only web (until 20000 (expect-text (css "#log") "read 1,2,30,4; doubled 2,4,60,8; grid ok; stride invalid; source invalid; stale invalid; 132 made; 133 made")))
    (only blitz (until 20000 (expect-text (css "#log") "read 1,2,30,4; doubled 2,4,60,8; grid ok; stride invalid; source invalid; stale invalid; 132 unsupported; 133 unsupported")))
    (only dvui (until 20000 (expect-text (css "#log") "read 1,2,30,4; doubled 2,4,60,8; grid ok; stride invalid; source invalid; stale invalid; 132 unsupported; 133 unsupported")))
    (expect-law)))
