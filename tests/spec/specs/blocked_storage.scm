; A browser that blocks site data (`?blocked-storage`, platforms/web/www/test-blocked-storage.js):
; a read of `localStorage` and of `sessionStorage` throws. The app starts with its two
; `View.persist` subscriptions, each operation of both areas answers `Failed`, and no task stops.
(test "blocked storage: every operation gives Failed"
  (setup
    (app "tests/spec/blocked_storage.roc")
    (page "/blocked_storage/?blocked-storage")
    (hosts web))
  (steps
    (expect-text (css "#a") "a: - failed")
    (expect-text (css "#b") "b: - failed")
    (click (role button :name "Run"))
    (expect-text (css "#session") "session: load failed, store failed, forget failed, keys failed, clear failed")
    (expect-text (css "#local") "local: load failed, store failed, forget failed, keys failed, clear failed, durable failed")
    (expect-no-task-errors)
    (expect-law)))
