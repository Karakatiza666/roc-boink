; `<boink:query>` in a page and in a layout, and `ctx.at(field).debounce!` in a layout
; (the routes of tests/boink/routes_query). The layout loads its team at the mount. A page loads its user into the
; root layout's cache: a new parameter loads the new key, and the load of the old key lands under its
; own key. The page goes while its load runs: the load goes on and lands in the cache (`#cached`).
; Back within the max age: no request (the test clock does not move `io.now!` of a click, so the age
; past it is in the expects of core Query). The query in an `{#if}`: hidden, a stale key does not load;
; shown again, it does. The debounce: the last key press wins, 200 ms after it, `cancel!` drops it,
; and one load follows.
(test "query in a page and a layout: parameter, unmount, max age, debounce"
  (setup
    (app "tests/spec/route_query/app.roc")
    (initial-location "/route_query")
    (hosts web))
  (steps
    (expect-text (css "#page") "home")
    (expect-request :url "/t/a" :method "GET" :count 1)
    (stub-http "ann" :url "/u/1" :status 200 :body "ann" :after 100)
    (stub-http "bob" :url "/u/2" :status 200 :body "bob" :after 50)
    ; A page's mount loads its key.
    (click (css "#one"))
    (expect-text (css "#page") "user 1")
    (expect-text (css "#user") "loading")
    (expect-request :url "/u/1" :method "GET" :count 1)
    ; A new parameter: the new key loads, and the old load still lands under its own key.
    (click (css "#two"))
    (expect-text (css "#page") "user 2")
    (expect-request :url "/u/2" :method "GET" :count 1)
    (advance 50)
    (expect-text (css "#user") "bob")
    (expect-text (css "#cached") "loading")
    (advance 50)
    (expect-text (css "#user") "bob")
    (expect-text (css "#cached") "ann")
    ; Back within the max age: no request.
    (click (css "#one"))
    (expect-text (css "#user") "ann")
    (expect-request :url "/u/1" :method "GET" :count 1)
    ; The page goes while its load runs: the load lands in the layout's cache.
    (stub-http "ann2" :url "/u/1" :status 200 :body "ann 2" :after 100)
    (click (css "#reload"))
    (expect-text (css "#user") "ann")
    (expect-request :url "/u/1" :method "GET" :count 2)
    (click (css "#home"))
    (advance 100)
    (expect-text (css "#page") "home")
    (expect-text (css "#cached") "ann 2")
    ; Hidden, the query loads nothing; shown again, it loads the stale key.
    (click (css "#one"))
    (click (css "#off"))
    (click (css "#reload"))
    (expect-request :url "/u/1" :method "GET" :count 2)
    (stub-http "ann3" :url "/u/1" :status 200 :body "ann 3")
    (click (css "#off"))
    (expect-text (css "#user") "ann 3")
    (expect-request :url "/u/1" :method "GET" :count 3)
    ; The debounce in the layout.
    (stub-http "bc" :url "/t/bc" :status 200 :body "team bc")
    (fill (css "#type") "b")
    (advance 150)
    (fill (css "#type") "bc")
    (advance 150)
    (expect-text (css "#filter") "a")
    (advance 50)
    (expect-text (css "#filter") "bc")
    (expect-text (css "#team") "team bc")
    (expect-request :url "/t/b" :method "GET" :count 0)
    (expect-request :url "/t/bc" :method "GET" :count 1)
    (fill (css "#type") "x")
    (click (css "#stop"))
    (advance 300)
    (expect-text (css "#filter") "bc")
    (expect-law)))
