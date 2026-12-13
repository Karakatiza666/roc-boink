; RT11 on the Blitz host (tests/blitz/leave/app.roc with the argument `handler`): a main window with
; an `on_close` decides its close itself, so a mounted `<boink:leave>` asks nothing there: the
; handler runs (it counts the closes here) and the window stays.
(test "leave: an on_close handler runs in place of the question"
  (setup
    (app "tests/blitz/leave/app.roc")
    (args "handler")
    (hosts blitz))
  (steps
    (fill (css "#draft") "x")
    (close-window)
    (expect-held "none")
    (expect-text (css "#closes") "closes: 1")
    (only blitz (host expect asked 0))
    (expect-law)))
