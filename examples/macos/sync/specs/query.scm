; A load on a `Loaded` cache on the macOS platform (`io.now!` and `Ctx.top` on its engine). A key with
; no entry is "loading". The page Home has two mounts of the key u/1: one request. The load is the app's:
; the page goes before the answer and the answer still lands. Back within the max age: no request.
; Invalidate: one request, the old value shows while it runs. A failure shows and does not load
; again by itself; Recheck after the max age loads again. `run-effect N` answers the Nth request.
(test "Sync: a load dedupes, loads at the root, keeps the max age, invalidates, rechecks"
  (setup
    (app "examples/macos/sync/app.roc" macos))
  (steps
    (expect-visible (text "user: loading"))
    (stub-http "ann" :url "/u/1" :status 200 :body "ann")
    (click (role button :name "Home"))
    (expect-visible (text "user: loading"))
    (expect-pending-effects 1)
    ; The page goes while the load runs: its answer lands.
    (click (role button :name "Other"))
    (run-effect 1)
    (expect-pending-effects 0)
    (expect-visible (text "user: ann"))
    (expect-visible (text "load: idle"))
    ; Back within the max age: the cached value, no request.
    (click (role button :name "Home"))
    (expect-visible (text "user: ann"))
    (expect-pending-effects 0)
    ; Invalidate: one request; the old value shows while it runs.
    (stub-http "ann2" :url "/u/1" :status 200 :body "ann 2")
    (click (role button :name "Invalidate"))
    (expect-pending-effects 1)
    (expect-visible (text "load: loading"))
    (expect-visible (text "user: ann"))
    (run-effect 2)
    (expect-visible (text "user: ann 2"))
    ; A failure shows, and does not load again by itself.
    (stub-http "gone" :url "/u/2" :status 500 :body "no")
    (click (role button :name "Next"))
    (expect-pending-effects 1)
    (run-effect 3)
    (expect-visible (text "user: failed"))
    (advance 1000)
    (expect-pending-effects 0)
    ; A recheck after the max age loads again.
    (stub-http "back" :url "/u/2" :status 200 :body "bob")
    (advance 60000)
    (click (role button :name "Recheck"))
    (expect-pending-effects 1)
    (run-effect 4)
    (expect-visible (text "user: bob"))
    (expect-law)))
