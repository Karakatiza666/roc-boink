; The shared GPU spec list (docs/design/gpu-worker-design.md 9.1), the hosts with no GPU library
; in the app: DVUI and macOS. `GpuDevice.open!` gets status 3 for kind 120 with a text that says
; why (design 6.3): the library that is not in the app (DVUI "the boink_gpu library", the same
; on every OS; macOS libboink_gpu.dylib). spec-dvui-gpu runs the GPU specs on DVUI with the library. The web and Blitz run
; gpu_kinds.scm instead. The DVUI and macOS twins are tests/boink/target_dvui_gpu and
; tests/boink/target_macos_gpu (the same button and log, with the labels of their templates).
; Each host has its own line (`only`) and its own golden (gpu_unsupported.HOST.verdict).
(test "GPU unsupported: a host with no GPU path answers status 3 with its name"
  (setup
    (app "tests/spec/gpu.roc")
    (app "tests/boink/target_dvui_gpu/app.roc" dvui)
    (app "tests/boink/target_macos_gpu/app.roc" macos)
    (seed 1)
    (hosts dvui macos))
  (steps
    (only dvui (click (css "#kinds")))
    (advance 100)
    (only dvui (expect-text (css "#log") "unsupported: core GpuDevice: the boink_gpu library is not in this app"))
    (only macos (click (role button :name "kinds")))
    (advance 100)
    (only macos (expect-visible (text "unsupported: core GpuDevice: libboink_gpu.dylib is not in this app")))
    (expect-law)))
