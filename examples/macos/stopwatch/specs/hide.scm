; MS-H1: a close of the window hides it (`visible={false}`), and the app keeps running with its
; timer (platforms/macos/engine/lifecycle.zig `keepRunning`). A click on the Dock icon
; (`reopen`) shows the window again.
(test "Stopwatch: close hides the window, reopen shows it"
  (setup
    (app "examples/macos/stopwatch/app.roc" macos))
  (steps
    (click (role button :name "Start"))
    (close-window)
    (expect-held "close")
    (expect-attr (role window :name "Stopwatch") "visible" "false")
    (only macos (expect-running))
    (expect-subs 2)
    (advance 300)
    (only macos (reopen))
    (expect-attr (role window :name "Stopwatch") "visible" "true")
    (expect-subs 1)
    (expect-text (css "text" :nth 0) "0:00.30")
    (only macos (expect-running))
    (expect-law)))
