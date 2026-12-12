; JF4: the handler modifiers on the handlers of a component (tests/parity/mods/Tick.boink): the
; use's `scope.modes` masks the write modes, not the modifiers.
(test "JF4 |prevent and |stop in a component"
  (setup
    (app "tests/parity/mods/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    ; `|prevent` on the span around the checkbox: its click handler runs, the click does not toggle it, so no `change`.
    (click (css "#c-prevent"))
    (expect-checked (css "#c-prevent") false)
    (expect-text (css "#c-n") "1")
    (expect-text (css "#c-changes") "0")
    ; The click bubbles to the handler around the component.
    (expect-text (css "#outer") "1")
    ; `|stop` on the button: the handler around it does not run.
    (click (css "#c-stop"))
    (expect-text (css "#c-n") "2")
    (expect-text (css "#outer") "1")
    (expect-law)))
