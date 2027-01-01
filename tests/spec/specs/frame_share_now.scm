; The capture check of the frame loop (platforms/web/host/host.zig `dbgCapture`) on
; tests/spec/frame_share.roc: the host is one holder more of a part of the model, and the turn that
; does it tells it. No GPU is used.
(test "Capture check: a turn that gives a part of the model one more holder is told"
  (setup
    (app "tests/spec/frame_share.roc")
    (hosts web))
  (steps
    (only web (until 10000 (host expect frame-stats turns 1)))
    (advance 16)
    (wait 10)
    (expect-law)
    (click (css "#share"))
    (advance 16)
    (wait 10)
    (expect-promise "broken promise: model capture: something outside the model holds a part of the model (refcount 3, 2 in the model), so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs")))
