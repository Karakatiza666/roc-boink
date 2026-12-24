; The render spec (docs/design/gpu-game-design.md 5) on tests/spec/gpu_render.roc: render passes
; from a task (`Render.submit!`), each picture a 4 by 4 texture that a kernel reads back. The
; words are pixels, the red channel in the low byte. Depth: the near red triangle wins with a
; depth texture, the later blue one without. The tinted quad: an indexed instanced draw with a
; storage buffer, a dynamic uniform, a texture and a sampler; `Keep`, a scissor, a viewport,
; blending; `WriteTexture`. Then what the host refuses, and the `Target` surface of a canvas.
; Every host with a render path runs it: the web (zig build spec-web-gpu) and Blitz (zig build
; spec-blitz).
(test "GPU render: draws, the errors of a pass and the Target surface"
  (setup
    (app "tests/spec/gpu_render.roc")
    (hosts web blitz))
  (steps
    (click (css "#draw"))
    (until 10000 (expect-text (css "#log") "depth ff0000ff; no depth ffff0000; one pipeline yes; one ffffffff,ff000000; two ffffffff,ffffffff; second tint 8000ff00,8000ff00; kept ffffffff,8000ff00; scissor ffffffff,ff000000; viewport ff000000,ffffffff; alpha ff80ff80; add 8000ff80; write texture ff000000,01010101,02020202,03030303,04040404,ff000000"))
    (click (css "#errors"))
    (until 10000 (expect-text (css "#log") "depth ff0000ff; no depth ffff0000; one pipeline yes; one ffffffff,ff000000; two ffffffff,ffffffff; second tint 8000ff00,8000ff00; kept ffffffff,8000ff00; scissor ffffffff,ff000000; viewport ff000000,ffffffff; alpha ff80ff80; add 8000ff80; write texture ff000000,01010101,02020202,03030303,04040404,ff000000 | shader invalid; entry invalid; few entries invalid; wrong entry invalid; no group invalid; depth size invalid command 0; draw outside invalid command 0; pass in pass invalid command 1; open pass invalid command 1; compute in pass invalid command 1; sampled target invalid command 0; stale group invalid command 1; short write invalid command 0; write past the edge invalid command 0"))
    (click (css "#surface"))
    (until 10000 (expect-text (css "#log") "depth ff0000ff; no depth ffff0000; one pipeline yes; one ffffffff,ff000000; two ffffffff,ffffffff; second tint 8000ff00,8000ff00; kept ffffffff,8000ff00; scissor ffffffff,ff000000; viewport ff000000,ffffffff; alpha ff80ff80; add 8000ff80; write texture ff000000,01010101,02020202,03030303,04040404,ff000000 | shader invalid; entry invalid; few entries invalid; wrong entry invalid; no group invalid; depth size invalid command 0; draw outside invalid command 0; pass in pass invalid command 1; open pass invalid command 1; compute in pass invalid command 1; sampled target invalid command 0; stale group invalid command 1; short write invalid command 0; write past the edge invalid command 0 | one target; sized; storage of a target invalid; target of a storage invalid"))
    (expect-law)))
