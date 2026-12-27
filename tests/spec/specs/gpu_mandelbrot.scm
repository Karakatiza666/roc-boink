; packages/mandelbrot on the GPU (docs/design/gpu-worker-design.md 8.3): each view is drawn with
; `render!` (with no present, tests/spec/mandelbrot_gpu.roc), the final states are read back and
; compared with the CPU twin of the kernel.
(test "GPU Mandelbrot: the states of the GPU kernels equal the CPU twins"
  (setup
    (app "tests/spec/mandelbrot_gpu.roc")
    (hosts web blitz))
  (steps
    (click (css "#direct"))
    (until 30000 (expect-text (css "#log") "direct ok: 48x32, 0 counts differ, 0 of 6144 state words differ, 0 unfinished, detail"))
    (click (css "#perturb"))
    (until 30000 (expect-text (css "#log") "direct ok: 48x32, 0 counts differ, 0 of 6144 state words differ, 0 unfinished, detail | perturb ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail"))
    (click (css "#deep"))
    (until 30000 (expect-text (css "#log") "direct ok: 48x32, 0 counts differ, 0 of 6144 state words differ, 0 unfinished, detail | perturb ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail | deep ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail"))
    (click (css "#bla"))
    (until 30000 (expect-text (css "#log") "direct ok: 48x32, 0 counts differ, 0 of 6144 state words differ, 0 unfinished, detail | perturb ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail | deep ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail | bla ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail"))
    (click (css "#series"))
    (until 30000 (expect-text (css "#log") "direct ok: 48x32, 0 counts differ, 0 of 6144 state words differ, 0 unfinished, detail | perturb ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail | deep ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail | bla ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail | series ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail"))
    (click (css "#four-k"))
    (until 40000 (expect-text (css "#log") "direct ok: 48x32, 0 counts differ, 0 of 6144 state words differ, 0 unfinished, detail | perturb ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail | deep ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail | bla ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail | series ok: 48x32, 0 counts differ, 0 of 9216 state words differ, 0 unfinished, detail | 4k ok: 3840x2160, 0 of 7 states differ, detail"))
    (expect-law)))
