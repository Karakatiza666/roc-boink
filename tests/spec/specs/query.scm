; `View.load` on a `Loaded` cache (tests/spec/query.roc) on the web runner, whose stubs answer on
; the test clock. A key with no entry is `loading`. Two nodes of the key u/1 on the page Home: one
; request (the second node joins the load of the first). The
; load is the root's: the page goes before the answer, and the answer still lands. Back within the
; max age: no request. `invalidate`: one request, the old value shows while it runs. The page goes
; and comes back while a load runs: the new nodes join it (no second request). A failure shows and
; does not load again by itself. `recheck` after the max age: one request.
(test "View.load: dedupe, root load, max age, invalidate, recheck, failure"
  (setup
    (app "tests/spec/query.roc")
    (hosts web))
  (steps
    (expect-text (css "#state") "loading")
    (stub-http "ann" :url "/u/1" :status 200 :body "ann" :after 100)
    (click (css "#home"))
    (expect-text (css "#state") "loading")
    (expect-request :url "/u/1" :method "GET" :count 1)
    ; The page goes while the load runs: its answer lands.
    (click (css "#other"))
    (advance 100)
    (expect-text (css "#state") "ann")
    (expect-text (css "#loading") "idle")
    ; Back within the max age: the cached value, no request.
    (click (css "#home"))
    (expect-text (css "#state") "ann")
    (expect-request :url "/u/1" :method "GET" :count 1)
    ; Invalidate: one request; the old value shows while it runs.
    (stub-http "ann2" :url "/u/1" :status 200 :body "ann 2" :after 100)
    (click (css "#invalidate"))
    (expect-text (css "#loading") "loading")
    (expect-text (css "#state") "ann")
    (expect-request :url "/u/1" :method "GET" :count 2)
    (advance 100)
    (expect-text (css "#state") "ann 2")
    ; Away and back while a load runs: the new nodes join it.
    (stub-http "ann3" :url "/u/1" :status 200 :body "ann 3" :after 100)
    (click (css "#invalidate"))
    (click (css "#other"))
    (click (css "#home"))
    (advance 100)
    (expect-text (css "#state") "ann 3")
    (expect-request :url "/u/1" :method "GET" :count 3)
    ; A failure shows, and does not load again by itself.
    (stub-http "gone" :url "/u/2" :status 500 :body "no")
    (click (css "#next"))
    (expect-text (css "#state") "failed")
    (advance 1000)
    (expect-text (css "#state") "failed")
    (expect-request :url "/u/2" :method "GET" :count 1)
    ; A recheck after the max age loads again.
    (stub-http "back" :url "/u/2" :status 200 :body "bob")
    (advance 60000)
    (click (css "#recheck"))
    (expect-text (css "#state") "bob")
    (expect-request :url "/u/2" :method "GET" :count 2)
    (expect-law)))
