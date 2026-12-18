; A key that is debounced (a search as you type): three changes inside the pause make one new key, so
; one request, after the last change.
(test "Sync: a debounced key loads once per pause"
  (setup
    (app "examples/macos/sync_tpl/app.roc" macos))
  (steps
    (stub-http "ann" :url "/u/1" :status 200 :body "ann")
    (click (role button :name "Home"))
    (expect-pending-effects 1)
    (run-effect 1)
    (expect-visible (text "user: ann"))
    (click (role button :name "Debounce 3"))
    (advance 100)
    (click (role button :name "Debounce 4"))
    (advance 100)
    (click (role button :name "Debounce 3"))
    (advance 200)
    (expect-pending-effects 0)
    (stub-http "cy" :url "/u/3" :status 200 :body "cy")
    (advance 100)
    (expect-pending-effects 1)
    (run-effect 2)
    (expect-visible (text "user: cy"))
    (expect-pending-effects 0)
    (expect-law)))
