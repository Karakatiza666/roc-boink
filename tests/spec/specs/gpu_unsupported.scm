; The shared GPU spec list (docs/design/gpu-worker-design.md 9.1), the hosts with no GPU path:
; DVUI, Blitz and macOS. `GpuDevice.open!` gets status 3 for kind 120 with the text `not on
; <host>` (design 6.3), so the first group logs `unsupported: not on <host>`. The web runs
; gpu_kinds.scm instead. The DVUI and macOS twins are tests/boink/target_dvui_gpu and
; tests/boink/target_macos_gpu (the same button and log, with the labels of their templates).
; Each host has its own line (`only`) and its own golden (gpu_unsupported.HOST.verdict).
(test "GPU unsupported: a host with no GPU path answers status 3 with its name"
  (setup
    (app "tests/spec/gpu.roc")
    (app "tests/boink/target_dvui_gpu/app.roc" dvui)
    (app "tests/boink/target_macos_gpu/app.roc" macos)
    (seed 1)
    (hosts dvui blitz macos))
  (steps
    (only dvui blitz (click (css "#kinds")))
    (advance 100)
    (only dvui (expect-text (css "#log") "unsupported: not on dvui"))
    (only blitz (expect-text (css "#log") "unsupported: not on blitz"))
    (only macos (click (role button :name "kinds")))
    (advance 100)
    (only macos (expect-visible (text "unsupported: not on macos")))
    (expect-law)))
