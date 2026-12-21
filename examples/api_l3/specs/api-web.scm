; The api example (examples/api_l3/app.roc) with the browser's own fetch against the dev server
; (platforms/web/www/serve.mjs): the users, a 422 from the server's own validation, search, a
; flaky endpoint (a 503 once per id), a streamed response (/ndjson, four lines 40 ms apart), an
; upload of 256 KiB whose progress reaches the whole body (stream.js reads the XHR's upload events),
; and the cookie login (/login sets a cookie, /me names it: the default sends it, `credentials(Omit)`
; does not). The replies come in real time, so each check is a bounded `until`; the retry's wait is a
; timer on the test clock, so a real `wait` lets the 503 come, then `advance 300` ends the wait.
; No `expect-law` at the end: the quiet wait counts a streamed fetch as pending until its body is read
; with `arrayBuffer` or `text`, and stream.js reads it with a reader (fetch_directives.scm ends the same way).
; Web only: the staged answers of api.scm run on the native runner too, and the Blitz host has no
; cookie jar (api-blitz.scm).
(test "API on the dev server: 422, search, retry, stream, upload progress, cookie login"
  (setup
    (app "examples/api_l3/app.roc")
    (hosts web))
  (steps
    (click (css "#refresh"))
    (until 5000 (expect-text (css "#list") "3 users"))
    ; The server's validation: both fields are refused, then a valid user is created.
    (click (css "#create"))
    (until 5000 (expect-text (css "#created") "not created"))
    (expect-text (css "#name-error") "is required")
    (expect-text (css "#email-error") "must be an address")
    (fill (css "#name") "dora")
    (fill (css "#email") "dora@example.com")
    (click (css "#create"))
    (until 5000 (expect-text (css "#created") "created dora"))
    (expect-text (css "#name-error") "")
    (click (css "#refresh"))
    (until 5000 (expect-text (css "#list") "4 users"))
    (fill (css "#query") "bo")
    (until 5000 (expect-text (css "#hits") "bob"))
    (fill (css "#query") "zz")
    (until 5000 (expect-text (css "#hits") "no hits"))
    ; A 503 once, then the retry: the GET gives the second answer, the POST with no key the 503.
    (click (css "#flaky-get"))
    (wait 300)
    (advance 300)
    (until 5000 (expect-text (css "#flaky-out") "ok 0"))
    (click (css "#flaky-post"))
    (until 5000 (expect-text (css "#flaky-out") "error: The server answered 503"))
    ; The stream: every line, then the end.
    (click (css "#stream"))
    (until 5000 (expect-text (css "#stream-out") "stream done"))
    (expect-text (css "#lines") "{\"n\":1}|{\"n\":2}|{\"n\":3}|{\"n\":4}")
    ; The upload: the last progress is the whole body.
    (click (css "#upload"))
    (until 5000 (expect-text (css "#upload-out") "uploaded 262144 bytes: ok (progress reached 262144)"))
    ; The cookie: none before the login, sent by default after it, not with Omit.
    (click (css "#whoami"))
    (until 5000 (expect-text (css "#me") "not signed in"))
    (click (css "#login"))
    (until 5000 (expect-text (css "#me") "signed in as ann"))
    (click (css "#whoami-omit"))
    (until 5000 (expect-text (css "#me") "not signed in"))
    (click (css "#whoami"))
    (until 5000 (expect-text (css "#me") "signed in as ann"))
    (expect-text (css "#jar-note") "")))
