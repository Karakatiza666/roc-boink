; JF4: `|prevent|stop` on one handler; `|prevent` on an ancestor cancels the click of a
; checkbox with no click handler of its own (the flags of the handlers an event runs are ORed);
; `|stop` on one of the two `input` handlers of a field (its `bind:value` and its
; `oninput|stop`): both run, as in the DOM, and the handler around the field does not.
(test "JF4 |prevent|stop together, |prevent around a checkbox, |stop beside another handler"
  (setup
    (app "tests/parity/mods/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (click (css "#b-both"))
    (expect-checked (css "#b-both") false)
    (expect-text (css "#clicks") "1")
    (expect-text (css "#changes") "0")
    (expect-text (css "#outer") "0")
    (click (css "#a-box"))
    (expect-checked (css "#a-box") false)
    (expect-text (css "#clicks") "2")
    (expect-text (css "#changes") "0")
    (fill (css "#t-field") "x")
    (expect-text (css "#text") "x")
    (expect-text (css "#clicks") "3")
    (expect-text (css "#outer") "0")
    (expect-law)))
