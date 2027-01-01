; The `cpu_ns` of the FrameStats report on the DVUI spec host: the time of the last turn
; (tests/dvui/apps/frame_cpu/app.roc).
(test "Frame counters: the report has the time of a turn"
  (setup
    (app "tests/dvui/apps/frame_cpu/app.roc" dvui)
    (hosts dvui))
  (steps
    (only dvui (host sim))
    (advance 16)
    (advance 16)
    (advance 16)
    (click (css "#show"))
    (expect-text (css "#shown") "timed")))
