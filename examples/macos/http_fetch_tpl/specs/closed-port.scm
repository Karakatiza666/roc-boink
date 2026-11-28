; Upstream's closed-port.scm: a stubbed connection refusal shows a network error and its
; message. `stub-http-reject` names the URL as its label (upstream's `fail-http`).
(test "HTTP fetch: a closed port"
  (setup
    (app "examples/macos/http_fetch_tpl/app.roc" macos))
  (steps
    (fill (css "text-field") "http://127.0.0.1:9/")
    (submit (css "form"))
    (expect-pending-effects 1)
    (expect-disabled (role button :name "Cancel") false)
    (stub-http-reject "http://127.0.0.1:9/" :kind network :detail "Could not connect to the server.")
    (run-effect 1)
    (expect-pending-effects 0)
    (expect-visible (text "NETWORK"))
    (expect-visible (text "#1: Could not connect to the server."))
    (expect-visible (text "The start of the body appears here."))
    (expect-disabled (role button :name "Cancel") true)
    (expect-law)))
