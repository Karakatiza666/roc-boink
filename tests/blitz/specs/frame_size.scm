; A new size of its canvas gives an idle frame loop one turn more (platforms/blitz/host/src/game.rs).
; The web has this in tests/e2e/binds_web.mjs, DVUI in tests/spec/specs/gpu_frame.scm.
(test "Idle frame loop: one turn in the new size of its canvas"
  (setup
    (app "tests/blitz/specs/frame_size.roc")
    (hosts blitz))
  (steps
    (only blitz (size 400 300))
    (advance 100)
    (expect-text (css "#shown") "turns 1 size 200x40")
    (advance 100)
    (expect-text (css "#shown") "turns 1 size 200x40")
    (only blitz (size 300 300))
    (advance 100)
    (expect-text (css "#shown") "turns 2 size 150x40")
    (advance 100)
    (expect-text (css "#shown") "turns 2 size 150x40")
    (expect-law)))
