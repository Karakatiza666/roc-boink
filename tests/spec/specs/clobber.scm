; Form fields named as properties that an event's way through the page could read: tests/spec/clobber.
; A click on a form's button runs its handler (1 more), then the one around the forms (10 more).
(test "clobber: a field's name takes no event from the page"
  (setup
    (app "tests/spec/clobber/app.roc")
    (hosts web))
  (steps
    (click (css "#l-__boink"))
    (expect-text (css "#n") "11")
    (click (css "#l-__boinkLeaving"))
    (expect-text (css "#n") "22")
    (expect-law)
    (click (css "#l-parentNode"))
    (expect-text (css "#n") "33")
    (click (css "#l-assignedSlot"))
    (expect-text (css "#n") "44")
    (click (css "#l-host"))
    (expect-text (css "#n") "55")
    (click (css "#l-addEventListener"))
    (expect-text (css "#n") "66")
    (click (css "#l-getRootNode"))
    (expect-text (css "#n") "77")
    (expect-law)))
