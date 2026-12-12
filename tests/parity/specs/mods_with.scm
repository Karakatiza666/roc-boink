; JF4: the handler modifiers on handlers with a `Ctx` (`With`: they call `ctx.log!`).
(test "JF4 |prevent and |stop on a handler with a Ctx"
  (setup
    (app "tests/parity/mods/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    ; `|prevent` on the span around the checkbox: its click handler runs, the click does not toggle it, so no `change`.
    (click (css "#w-prevent"))
    (expect-checked (css "#w-prevent") false)
    (expect-text (css "#clicks") "1")
    (expect-text (css "#changes") "0")
    ; The click bubbles to the handler around it.
    (expect-text (css "#outer") "1")
    ; `|stop` on the button: the handler around it does not run.
    (click (css "#w-stop"))
    (expect-text (css "#clicks") "2")
    (expect-text (css "#outer") "1")
    (expect-law)))
