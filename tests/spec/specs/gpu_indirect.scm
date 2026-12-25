; The indirect ops (CMDS 3.5: DispatchIndirect, DrawIndirect, DrawIndexedIndirect) on
; tests/spec/gpu_indirect.roc: a kernel writes the arguments, an indirect dispatch runs 3
; workgroups from them, and a vertex shader reads the storage buffer that they wrote, in a direct
; draw, an indirect draw and an indexed indirect draw. Then what the host refuses: a buffer with
; no Indirect usage, an offset that is not a multiple of 4, arguments past the end (the last offset
; that fits runs), a stale handle, a dispatch that writes its own arguments, and the pass rules.
; Each picture is row 0 of the target; the red channel is in the low byte. The web runs it (zig
; build spec-web-gpu) and DVUI (zig build -Dgpu spec-dvui-gpu); Blitz answers Unsupported.
(test "GPU indirect: arguments from a buffer, and vertex shaders that read storage"
  (setup
    (app "tests/spec/gpu_indirect.roc")
    (app "tests/spec/gpu_indirect_dvui.roc" dvui)
    (hosts web dvui))
  (steps
    (only dvui (host sim))
    (click (css "#indirect"))
    (until 10000 (expect-text (css "#log") "limit yes; dispatched 1,2,3,0; storage ff000000,ff0000ff,ff0000ff,ff000000; draw ff000000,ff0000ff,ff0000ff,ff000000; indexed ff000000,ff0000ff,ff0000ff,ff0000ff"))
    (click (css "#errors"))
    (until 10000 (expect-text (css "#log") "limit yes; dispatched 1,2,3,0; storage ff000000,ff0000ff,ff0000ff,ff000000; draw ff000000,ff0000ff,ff0000ff,ff000000; indexed ff000000,ff0000ff,ff0000ff,ff0000ff | dispatch usage invalid command 0, offset invalid command 0, past invalid command 0, last ran, stale invalid command 0, own invalid command 0, in pass invalid command 3; draw usage invalid command 3, offset invalid command 3, past invalid command 3, last ran, outside invalid command 0; indexed usage invalid command 4, offset invalid command 4, past invalid command 4, last ran"))
    (expect-law)))
