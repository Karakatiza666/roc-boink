; JF4: the handler modifiers on a plain element (tests/parity/mods). The mutants that drop
; `|prevent` and `|stop` in runtime.js and in the Blitz router die here.
(test "JF4 |prevent and |stop on a plain element"
  (setup
    (app "tests/parity/mods/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    ; `|prevent` on the span around the checkbox: its click handler runs, the click does not toggle it, so no `change`.
    (click (css "#p-prevent"))
    (expect-checked (css "#p-prevent") false)
    (expect-text (css "#clicks") "1")
    (expect-text (css "#changes") "0")
    ; The click bubbles to the handler around it.
    (expect-text (css "#outer") "1")
    ; `|stop` on the button: the handler around it does not run.
    (click (css "#p-stop"))
    (expect-text (css "#clicks") "2")
    (expect-text (css "#outer") "1")
    (expect-law)))
