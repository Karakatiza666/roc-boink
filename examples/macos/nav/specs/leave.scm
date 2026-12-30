; MS-L1: `<boink:leave>` on the implicit window (platforms/macos/engine/lifecycle.zig). While the
; draft has text, the guard holds the router's push, and the close of the window and Quit show the
; host's sheet "Discard unsaved changes?". Cancel keeps the app; Discard closes the window, and the
; app ends. With an empty draft, Quit ends the app at once (`quit-free.scm`).
(test "Leave guard: the implicit window asks before it closes"
  (setup
    (app "examples/macos/nav/app.roc" macos)
    (initial-location "/start"))
  (steps
    (fill (label "Draft") "x")
    (click (role button :name "Push"))
    (expect-current-location "/start")
    (close-window)
    (expect-held "close")
    (only macos
      (answer-question "Cancel")
      (expect-quit none)
      (quit)
      (expect-quit waiting)
      (answer-question "Cancel")
      (expect-quit canceled))
    (close-window)
    (expect-held "close")
    (only macos
      (answer-question "Discard")
      (expect-quit done))
    (expect-held "none")
    (expect-law)))
