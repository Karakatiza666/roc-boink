; The fetch example (examples/fetch/app.roc) with staged responses: each request
; waits until `run-effect` answers it from its stub, in any order; a 404 is a
; response; a rejected request and a timeout reach the app as `HttpErr`.
(test "Fetch: stubbed requests answered by run-effect"
  (setup (app "examples/fetch/app.roc"))
  (steps
    (expect-text (css "#state") "nothing yet")
    (expect-pending-effects 0)
    (stub-http "quote" :url "/quote" :status 200 :body "[\"one\",\"two\"]")
    (click (role button :name "Load"))
    (expect-text (css "#state") "loading")
    (expect-pending-effects 1)
    (run-effect 1)
    (expect-pending-effects 0)
    (expect-text (css "#state") "loaded: one two")
    (stub-http "missing" :url "/missing/quote" :status 404 :body "")
    (stub-http "echo" :url "/echo" :status 201 :body "hello back" :headers (("x-echo" "yes")))
    (click (role button :name "Load a 404"))
    (click (role button :name "Post"))
    (expect-pending-effects 2)
    (run-effect 3)
    (expect-text (css "#state") "echo 201: hello back (yes)")
    (run-effect 2)
    (expect-text (css "#state") "error: Request failed with status 404")
    (stub-http "down" :url "http://127.0.0.1:1/quote" :status 200 :body "")
    (stub-http-reject "down" :kind network :detail "refused")
    (click (role button :name "No server"))
    (run-effect 4)
    (expect-text (css "#state") "error: The request never completed")
    (stub-http-reject "/slow" :kind timeout :detail "")
    (click (role button :name "Too slow"))
    (run-effect 5)
    (expect-text (css "#state") "error: The request timed out")
    (expect-pending-effects 0)
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
