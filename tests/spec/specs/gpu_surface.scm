; The shared GPU spec list (docs/design/gpu-worker-design.md 9.1), the surface: `surface!` of one
; name twice is one surface, its size is the element's in device pixels, and `frame!` waits for the
; next frame of the display (here the test clock's).
(test "GPU surface: one surface per name, its size, a frame"
  (setup
    (app "tests/spec/gpu.roc")
    (app "tests/spec/gpu_dvui/app.roc" dvui)
    (hosts web blitz dvui))
  (steps
    (only dvui (host sim))
    (only dvui (host gpu-surface pic 40 20))
    (click (css "#surface"))
    (only web blitz (wait 500))
    (only dvui (await-work))
    (advance 16)
    (expect-text (css "#log") "one surface; 40x20; framed")
    (only dvui (host expect picture pic 40 20))
    (only dvui (host gpu-surface pic size 64 32))
    (only dvui (click (css "#surface")))
    (only dvui (await-work))
    (only dvui (expect-text (css "#log") "one surface; 40x20; framed | one surface; 64x32; framed"))
    (only dvui (host expect picture pic 64 32))
    (expect-law)))
