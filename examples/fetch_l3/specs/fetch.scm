; The fetch example (examples/fetch_l3/app.roc) with staged responses: each button starts a task
; (`Http.get(..).task(..)`), whose request the runner answers at once from its stub; a 404 is
; a response; a rejected request and a timeout reach the app as `Http.Problem`.
(test "Fetch: stubbed requests answered at once"
  (setup (app "examples/fetch_l3/app.roc"))
  (steps
    (expect-text (css "#state") "nothing yet")
    (stub-http "quote" :url "/quote" :status 200 :body "[\"one\",\"two\"]")
    (click (role button :name "Load"))
    (expect-text (css "#state") "loaded: one two")
    (stub-http "missing" :url "/missing/quote" :status 404 :body "")
    (stub-http "echo" :url "/echo" :status 201 :body "hello back" :headers (("x-echo" "yes")))
    (click (role button :name "Load a 404"))
    (expect-text (css "#state") "error: Request failed with status 404")
    (click (role button :name "Post"))
    (expect-text (css "#state") "echo 201: hello back (yes)")
    (stub-http "down" :url "http://127.0.0.1:1/quote" :status 200 :body "")
    (stub-http-reject "down" :kind network :detail "refused")
    (click (role button :name "No server"))
    (expect-text (css "#state") "error: The request never completed")
    (stub-http-reject "/slow" :kind timeout :detail "")
    (click (role button :name "Too slow"))
    (expect-text (css "#state") "error: The request timed out")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
