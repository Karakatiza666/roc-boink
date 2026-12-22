; A window with `onclose` under a `<boink:leave>` guard: the handler runs, and nothing asks.
(test "DVUI leave: onclose runs in place of the question"
  (setup
    (app "tests/dvui/apps/leave_close/app.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
    (fill (css "#draft") "x")
    (close-window)
    (expect-held "none")
    (expect-text (css "#closes") "1")
    (only dvui dvui-walk (host expect asked 0))
    (expect-law)))
