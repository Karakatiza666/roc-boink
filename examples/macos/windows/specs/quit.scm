; MS-L1: Quit with an edited `<window>` that has `onclose` (platforms/macos/engine/lifecycle.zig):
; the window hears `close` with `Quit` first. When the app keeps the text unsaved, the quit stops;
; when it saves the text ("Save when quitting"), the window is not edited any more and the app ends.
(test "Windows: a quit asks the edited window first"
  (setup
    (app "examples/macos/windows/app.roc" macos))
  (steps
    (fill (label "Note") "Milk")
    (only macos
      (quit)
      (expect-quit canceled))
    (expect-visible (text "Close requests: 0, quit requests: 1"))
    (expect-attr (role window :name "Untitled") "edited" "true")
    (check (role checkbox :name "Save when quitting"))
    (only macos
      (quit)
      (expect-quit done))
    (expect-visible (text "Close requests: 0, quit requests: 2"))
    (expect-attr (role window :name "Untitled") "edited" "false")
    (expect-law)))
