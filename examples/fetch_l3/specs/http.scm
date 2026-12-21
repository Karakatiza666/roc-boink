; The fetch example (examples/fetch_l3/app.roc; was tests/e2e/http_test.roc) with the browser's
; own fetch against platforms/web/www/serve.mjs: a GET with a JSON body, a 404, a POST with
; a body and a header (the server sends the body back, and the x-test header as x-echo), a
; request that does not complete, and one past its 100 ms timeout (/slow). The replies come
; in real time, so each check is a bounded `until`; the time limit is a timer on the test
; clock (since SP5e), so `advance 100` ends /slow (2 s) at once. Web only: the other runners answer
; requests from stubs (fetch.scm).
(test "http: real requests answered by the dev server"
  (setup
    (app "examples/fetch_l3/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#state") "nothing yet")
    (click (css "#load"))
    (until 5000 (expect-text (css "#state") "loaded: A real fetch, answered by the dev server."))
    (click (css "#load-missing"))
    (until 5000 (expect-text (css "#state") "error: Request failed with status 404"))
    (click (css "#post"))
    (until 5000 (expect-text (css "#state") "echo 200: hello (yes)"))
    (click (css "#unreachable"))
    (until 5000 (expect-text (css "#state") "error: The request never completed"))
    (click (css "#slow"))
    (advance 100)
    (until 5000 (expect-text (css "#state") "error: The request timed out"))
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
