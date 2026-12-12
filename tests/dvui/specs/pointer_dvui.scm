; The DVUI host's pointer events with its real geometry (row EV8; tests/spec/pointer_tpl/dvui.roc;
; the steps every runner shares are tests/spec/specs/pointer.scm and pointer_values.scm). A stroke
; on a canvas: the press's point in the canvas's box (`local`) and the moves of one frame as one
; `pointermove` with all its samples; the pointer lock of `onpointerdown|lock`: the moves go to the
; locked node with their `movement`, Escape and `ctx.unlock_pointer!()` end it (`lock` false).
(test "DVUI pointer: local points, samples of a frame, pointer lock"
  (setup
    (app "tests/spec/pointer_tpl/dvui.roc" dvui)
    (hosts dvui-walk))
  (steps
    ; a press at (20, 30) of the canvas, four moves to (120, 80) in one frame, a release
    (only dvui-walk (host stroke "#ink" 20 30 120 80 4))
    (expect-text (css "#inkout") "20,30 4@120,80")
    ; the lock: the move over the canvas goes to the locked node, upward
    (pointer-down (css "#lk"))
    (pointer-move (css "#ink"))
    (expect-text (css "#lockout") "d0 lock+ mup")
    (press "Escape")
    (expect-text (css "#lockout") "d0 lock+ mup lock-")
    (pointer-up (css "#lk"))
    (pointer-down (css "#lk"))
    (press (css "#unlock") "Enter")
    (expect-text (css "#lockout") "d0 lock+ mup lock- d0 lock+ lock-")
    (expect-law)))
