; A second Fetch supersedes the first (`latest!`): the first request is cancelled and no
; longer waits, only the second one is answered. The cancelled request is not answerable.
(test "HTTP fetch: a new Fetch supersedes the old one"
  (setup
    (app "examples/macos/http_fetch_tpl/app.roc" macos))
  (steps
    (fill (css "text-field") "https://example.com/a")
    (submit (css "form"))
    (expect-pending-effects 1)
    (fill (css "text-field") "https://example.com/b")
    (submit (css "form"))
    (expect-pending-effects 1)
    (expect-visible (text "Fetching https://example.com/b (#2)..."))
    (stub-http "a" :url "https://example.com/a" :status 200 :body "first")
    (stub-http "b" :url "https://example.com/b" :status 404 :body "no such page")
    (run-effect 2)
    (expect-pending-effects 0)
    (expect-visible (text "404"))
    (expect-visible (text "#2: 12 bytes from https://example.com/b"))
    (expect-visible (text "no such page"))
    (expect-law)))
