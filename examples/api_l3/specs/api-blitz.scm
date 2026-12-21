; The api example (examples/api_l3/app.roc) on the Blitz host, whose task layer answers a request by
; its `route` (METHOD, URL, status, body, delay in ms of the simulation's clock; the first route
; that matches answers). The list; a 422 whose field error shows beside its input; search as you
; type (`latest!`: the older query's answer, which comes last, is dropped); a report that Cancel
; stops (its answer writes nothing); a flaky GET whose 503 stays after its retries (300 ms, then
; 600 ms); and the cookie login: the host has no cookie jar, so /me still says 401 after the login,
; the section turns itself off and says so. The streams and the upload of api.scm and api-web.scm
; are read from real sockets, which the simulation has none of (net_tests.rs covers them).
(test "API on Blitz: routes, 422, latest!, cancel, retry, no cookie jar"
  (setup
    (app "examples/api_l3/app.roc")
    (seed 0)
    (hosts blitz))
  (steps
    (only blitz
      (host route GET "/api/users" 200 "[{\"id\":1,\"name\":\"ann\",\"email\":\"ann@example.com\"},{\"id\":2,\"name\":\"bob\",\"email\":\"bob@example.com\"}]")
      (host route POST "/api/users" 422 "{\"errors\":[{\"field\":\"name\",\"message\":\"is required\"}]}")
      (host route GET "/api/users?q=a" 200 "[{\"id\":1,\"name\":\"ann\",\"email\":\"\"},{\"id\":2,\"name\":\"bob\",\"email\":\"\"}]" 500)
      (host route GET "/api/users?q=a%20n" 200 "[{\"id\":1,\"name\":\"ann\",\"email\":\"\"}]" 100)
      (host route GET "/after/1500" 200 "\"ready\"" 1500)
      (host route GET "/flaky?id=0" 503 "try again")
      (host route POST "/login" 204 "")
      (host route GET "/me" 401 "no session"))
    (expect-text (css "#list") "not loaded")
    (click (css "#refresh"))
    (expect-text (css "#list") "2 users")
    (expect-text (css "#users") "ann <ann@example.com>bob <bob@example.com>")
    (fill (css "#email") "dora@example.com")
    (click (css "#create"))
    (expect-text (css "#created") "not created")
    (expect-text (css "#name-error") "is required")
    (expect-text (css "#email-error") "")
    (fill (css "#query") "a")
    (expect-text (css "#hits") "searching...")
    (fill (css "#query") "a n")
    (advance 100)
    (expect-text (css "#hits") "ann")
    (advance 400)
    (expect-text (css "#hits") "ann")
    (expect-text (css "#searches") "1")
    (click (css "#report"))
    (expect-text (css "#report-out") "building...")
    (click (css "#cancel"))
    (advance 1500)
    (expect-text (css "#report-out") "canceled")
    (click (css "#flaky-get"))
    (expect-text (css "#flaky-out") "trying...")
    (advance 300)
    (expect-text (css "#flaky-out") "trying...")
    (advance 600)
    (expect-text (css "#flaky-out") "error: The server answered 503")
    (click (css "#login"))
    (expect-text (css "#me") "not signed in")
    (expect-text (css "#jar-note") "This host keeps no cookies; native cookie jars come in 0.0.5.")
    (expect-law)))
