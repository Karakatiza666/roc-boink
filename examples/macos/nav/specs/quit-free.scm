; MS-L1: with no leave guard mounted (the draft is empty) and no edited window, Quit holds nothing:
; the app ends at once (platforms/macos/engine/lifecycle.zig).
(test "Leave guard: an empty draft lets the app quit"
  (setup
    (app "examples/macos/nav/app.roc" macos))
  (steps
    (fill (label "Draft") "x")
    (fill (label "Draft") "")
    (only macos
      (quit)
      (expect-quit done))
    (expect-law)))
