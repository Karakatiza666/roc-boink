; MS-L1: a close request of a `<window>` with `onclose` (platforms/macos/engine/lifecycle.zig): the
; app hears it with `Close`, edited or not, and the window stays until the app unmounts it (this
; app never does). `expect-held "close"`: the window did not close.
(test "Windows: a close request is the app's"
  (setup
    (app "examples/macos/windows/app.roc" macos))
  (steps
    (close-window)
    (expect-held "close")
    (expect-visible (text "Close requests: 1, quit requests: 0"))
    (fill (label "Note") "Milk")
    (close-window)
    (expect-held "close")
    (expect-visible (text "Close requests: 2, quit requests: 0"))
    (expect-count (role window :name "Untitled") 1)
    (only macos (expect-quit none))
    (expect-law)))
