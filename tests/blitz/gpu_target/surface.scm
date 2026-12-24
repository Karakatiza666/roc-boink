; The pixels of a `Target` surface on Blitz (docs/design/gpu-game-design.md 5): a task's list
; draws a red triangle over a black clear into `<canvas data-gpu="board">` with a `Screen`
; pipeline, and the surface takes the size of a wider canvas at the next list.
(test "GPU target: a list draws into the surface of a canvas, at the canvas's size"
  (setup
    (app "tests/spec/gpu_render.roc")
    (hosts blitz))
  (steps
    (click (css "#paint"))
    (until 30000 (expect-text (css "#log") "painted"))
    (only blitz (host surface-center "#board" 64 48 ff0000ff))
    (click (css "#wider"))
    (click (css "#paint"))
    (until 30000 (expect-text (css "#log") "painted | painted"))
    (only blitz (host surface-center "#board" 128 48 ff0000ff))
    (expect-law)))
