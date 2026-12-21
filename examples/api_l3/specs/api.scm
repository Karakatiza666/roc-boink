; The api example (examples/api_l3/app.roc) against staged answers: the web runner answers in the page
; (platforms/web/www/test-http.js) on the test clock (the native runner does not run `first!`'s key
; take, so the spec is not for it), so
; a request that is held (`:after`) is answered when `advance` reaches it. One session through
; the app: the list; a create that the server refuses with a 422 (its field errors show beside the
; inputs); a create that is clicked twice (`first!`: one request) and whose first try is a 503
; (a POST with an `idempotency-key` is retried, with the same key); search as you type (`latest!`:
; the answer to the older query, which comes last, is dropped; a space in the query is
; percent-encoded); a report that Cancel stops (its answer writes nothing); a flaky GET that is
; retried and a flaky POST with no key that is not; a streamed response read line by line, Stop
; in the middle, then a whole run (the last line has no newline). The Blitz host answers by
; routes (api-blitz.scm); the cookie login and the upload run against the dev server (api-web.scm).
(test "API: list, 422, first!, retry, latest!, cancel, stream"
  (setup
    (app "examples/api_l3/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#list") "not loaded")
    (stub-http "users" :url "/api/users" :status 200 :body "[{\"id\":1,\"name\":\"ann\",\"email\":\"ann@example.com\"},{\"id\":2,\"name\":\"bob\",\"email\":\"bob@example.com\"}]")
    (click (css "#refresh"))
    (expect-text (css "#list") "2 users")
    (expect-text (css "#users") "ann <ann@example.com>bob <bob@example.com>")
    ; A 422 names the fields: the email's message shows beside the email, the name has none.
    (stub-http "refused" :url "/api/users" :status 422 :body "{\"errors\":[{\"field\":\"email\",\"message\":\"must be an address\"}]}")
    (fill (css "#name") "dora")
    (fill (css "#email") "nope")
    (click (css "#create"))
    (expect-text (css "#created") "not created")
    (expect-text (css "#email-error") "must be an address")
    (expect-text (css "#name-error") "")
    (expect-request :url "/api/users" :method "POST" :header ("idempotency-key" "create-0") :count 1)
    ; Fixed, and clicked twice while the first request waits: one request. Its first answer is a 503,
    ; the retry (after 300 ms) has the same key, and the 201 adds the user.
    (stub-http "unavailable" :url "/api/users" :status 503 :body "no" :after 100)
    (fill (css "#email") "dora@example.com")
    (click (css "#create"))
    (click (css "#create"))
    (expect-text (css "#created") "saving...")
    (expect-request :url "/api/users" :method "POST" :header ("idempotency-key" "create-1") :count 1)
    (expect-request :url "/api/users" :method "POST" :header ("idempotency-key" "create-2") :count 0)
    (stub-http "created" :url "/api/users" :status 201 :body "{\"id\":3,\"name\":\"dora\",\"email\":\"dora@example.com\"}")
    (advance 100)
    (expect-text (css "#created") "saving...")
    (advance 300)
    (expect-request :url "/api/users" :method "POST" :header ("idempotency-key" "create-1") :count 2)
    (expect-text (css "#created") "created dora")
    (expect-text (css "#email-error") "")
    (expect-text (css "#users") "ann <ann@example.com>bob <bob@example.com>dora <dora@example.com>")
    ; Search: the answer to "a" (500 ms) comes after the answer to "a n" (100 ms) and is dropped.
    (stub-http "a" :url "/api/users?q=a" :status 200 :body "[{\"id\":1,\"name\":\"ann\",\"email\":\"\"},{\"id\":2,\"name\":\"bob\",\"email\":\"\"}]" :after 500)
    (stub-http "a n" :url "/api/users?q=a%20n" :status 200 :body "[{\"id\":1,\"name\":\"ann\",\"email\":\"\"}]" :after 100)
    (fill (css "#query") "a")
    (expect-text (css "#hits") "searching...")
    (fill (css "#query") "a n")
    (expect-request :url "/api/users?q=a%20n" :method "GET")
    (advance 100)
    (expect-text (css "#hits") "ann")
    (advance 400)
    (expect-text (css "#hits") "ann")
    (expect-text (css "#searches") "1")
    ; A report that is canceled: its answer, when it comes, writes nothing; the key is free again.
    (stub-http "report" :url "/after/1500" :status 200 :body "\"ready\"" :after 1500)
    (click (css "#report"))
    (click (css "#report"))
    (expect-request :url "/after/1500" :method "GET" :count 1)
    (expect-text (css "#report-out") "building...")
    (click (css "#cancel"))
    (expect-text (css "#report-out") "canceled")
    (advance 1500)
    (expect-text (css "#report-out") "canceled")
    (stub-http "report" :url "/after/1500" :status 200 :body "\"ready\"" :after 200)
    (click (css "#report"))
    (advance 200)
    (expect-text (css "#report-out") "report: ready")
    ; Flaky: a GET is retried (the 503 at once, the retry after 300 ms), a POST with no key is not.
    (stub-http "flaky get" :url "/flaky?id=0" :status 503 :body "try again")
    (click (css "#flaky-get"))
    (expect-request :url "/flaky?id=0" :method "GET" :count 1)
    (stub-http "flaky get" :url "/flaky?id=0" :status 200 :body "ok 0")
    (advance 300)
    (expect-request :url "/flaky?id=0" :method "GET" :count 2)
    (expect-text (css "#flaky-out") "ok 0")
    (stub-http "flaky post" :url "/flaky?id=1" :status 503 :body "try again")
    (click (css "#flaky-post"))
    (advance 1000)
    (expect-request :url "/flaky?id=1" :method "POST" :count 1)
    (expect-text (css "#flaky-out") "error: The server answered 503")
    ; A stream: a line for each chunk as it comes, Stop ends it ...
    (stub-http "stream" :url "/ndjson" :status 200 :after 10 :chunks ("{\"n\":1}\n" "{\"n\":2}\n" "{\"n\":3}") :every 20)
    (click (css "#stream"))
    (expect-text (css "#stream-out") "streaming...")
    (advance 10)
    (expect-text (css "#lines") "")
    (advance 20)
    (expect-text (css "#lines") "{\"n\":1}")
    (advance 20)
    (expect-text (css "#lines") "{\"n\":1}|{\"n\":2}")
    (click (css "#stop"))
    (expect-text (css "#stream-out") "stopped")
    (advance 40)
    (expect-text (css "#lines") "{\"n\":1}|{\"n\":2}")
    (expect-text (css "#stream-out") "stopped")
    ; ... and a whole run: the last line has no newline, and the end of the body gives it.
    (click (css "#stream"))
    (advance 10)
    (advance 20)
    (advance 20)
    (expect-text (css "#lines") "{\"n\":1}|{\"n\":2}")
    (advance 20)
    (expect-text (css "#lines") "{\"n\":1}|{\"n\":2}|{\"n\":3}")
    (expect-text (css "#stream-out") "stream done")
    (expect-law)))
