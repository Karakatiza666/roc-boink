; The shared GPU spec list (docs/design/gpu-worker-design.md 9.1), the surface: `surface!` of one
; name twice is one surface, its size is the element's in device pixels, and `frame!` waits for the
; next frame of the display (here the test clock's).
(test "GPU surface: one surface per name, its size, a frame"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web blitz))
  (steps
    (click (css "#surface"))
    (wait 500)
    (advance 16)
    (expect-text (css "#log") "one surface; 40x20; framed")
    (expect-law)))
