; RT6: the router's host on macOS (engine/nav.zig). The app's commands (`Router.push!`,
; `replace!`, `go!`) move the host's history and the event comes back on the port `boink.nav`,
; once, after the handler; the host's own Back, Forward and push (`back`, `forward`, `navigate`:
; Cmd+[, Cmd+], a deep link while the app runs) are heard the same way. A Back past the first
; entry and a Forward past the last do nothing: the app hears nothing.
(test "Router: push, replace, Back and Forward"
  (setup
    (app "examples/macos/nav/app.roc" macos)
    (initial-location "/start"))
  (steps
    (expect-current-location "/start")
    (expect-visible (text "/start at 0 seen 0"))
    (click (role button :name "Push"))
    (expect-current-location "/a?x=1")
    (expect-visible (text "/a?x=1 at 1 seen 1"))
    (click (role button :name "Replace"))
    (expect-visible (text "/b at 1 seen 2"))
    (click (role button :name "Back"))
    (expect-current-location "/start")
    (expect-visible (text "/start at 0 seen 3"))
    (click (role button :name "Back"))
    (expect-visible (text "/start at 0 seen 3"))
    (forward)
    (expect-current-location "/b")
    (expect-visible (text "/b at 1 seen 4"))
    (forward)
    (expect-visible (text "/b at 1 seen 4"))
    (back)
    (navigate "/deep")
    (expect-current-location "/deep")
    (expect-visible (text "/deep at 1 seen 6"))
    (forward)
    (expect-visible (text "/deep at 1 seen 6"))
    ; NV10: the host writes the history: a pop to the first entry, a replace and two pushes.
    (click (role button :name "Reset"))
    (expect-current-location "/r2")
    (expect-visible (text "/r2 at 2 seen 10"))
    (back)
    (expect-visible (text "/r1 at 1 seen 11"))
    (back)
    (expect-visible (text "/ at 0 seen 12"))
    (back)
    (expect-visible (text "/ at 0 seen 12"))
    (expect-law)))
