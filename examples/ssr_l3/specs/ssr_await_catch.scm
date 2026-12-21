; The `{:catch}` part of the page's `{#await}` (DP5), on each flavor: `/api/greet` refuses a
; name over 40 bytes with a 400, so the task fails with `The server answered 400` and the page shows it.
(test "ssr await catch: a refused greeting shows its error"
  (setup
    (page "/greet?name=AwaitCatch-0123456789-0123456789-0123456789")
    (hosts web))
  (steps
    (expect-status "/api/greet?name=AwaitCatch-0123456789-0123456789-0123456789" 400)
    (expect-adopted)
    (until 5000 (expect-text (css "#greet-err") "The server answered 400"))
    (expect-count (css "#greet-ok") 0)
    (expect-text (css "#hello") "Hello, AwaitCatch-0123456789-0123456789-0123456789!")))
