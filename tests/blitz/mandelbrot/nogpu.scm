; examples/blitz/mandelbrot with no GPU adapter: scripts/spec-driver.sh runs this spec with
; WGPU_BACKEND=metal, which has no adapter on Linux.
(test "Mandelbrot on Blitz with no GPU adapter: a message and no pass"
  (setup
    (app "examples/blitz/mandelbrot/app.roc")
    (hosts blitz))
  (steps
    (size 240 200)
    (until 30000 (expect-text (css "#message") "This machine has no GPU adapter, so there is no picture."))
    (expect-text (css "#passes") "0")
    (expect-law)))
