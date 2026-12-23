; Only `sessionStorage` is blocked: the subscription of the other area still gets the change of
; another tab (`page-script other-tab`), and the blocked one gets none.
(test "blocked storage: a blocked session area does not stop the other's events"
  (setup
    (app "tests/spec/blocked_storage.roc")
    (page "/blocked_storage/?blocked-storage=session")
    (hosts web))
  (steps
    (expect-text (css "#b") "b: - failed")
    (only web (host page-script other-tab))
    (expect-text (css "#a") "a: other")
    (expect-text (css "#b") "b: - failed")
    (expect-no-task-errors)
    (expect-law)))
