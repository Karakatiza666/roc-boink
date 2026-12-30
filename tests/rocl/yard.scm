; tests/rocl/yard on DVUI, with the GPU and no window: the level of Yard.rocl is drawn, and the middle
; of the picture is its floor. It needs the rocconstein checkout in .tmp/rocconstein (tests/rocl/run.sh).
; A frame loop reads no picture back: `picture-save` does it.
(test "Yard.rocl on DVUI: the floor of the level is drawn"
  (setup
    (app "tests/rocl/yard/app.roc")
    (app "tests/rocl/yard/app_dvui.roc" dvui)
    (hosts dvui))
  (steps
    (only dvui (host sim))
    (only dvui (host gpu-surface yard 640 360))
    (until 60000 (expect-text (css "#status") "ready"))
    (advance 16)
    (only dvui (await-work))
    (advance 16)
    (only dvui (await-work))
    (only dvui (host picture-save yard .tmp/rocl-yard.ppm))
    (only dvui (host expect picture yard 640 360 f3f2edff))))
