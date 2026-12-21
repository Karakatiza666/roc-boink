; A write while an `{#await}` task waits, check flavor (BOINK_CONSOLIDATE TC1, TC2). The model
; has a refcounted part the task does not read: `motd`, a long string from the server's flags.
; The click writes `count` while the greet task waits (the server answers after 500 ms). The
; render law must hold. Before TC1 the start's settle closure captured the call record with
; the model box, so the pending task held the model. The name comes from the query and is too
; long to be a small string: the task binds it at its start (D3) and holds it by design while
; it waits; the check host passes over the parts an await's task bound, and checks the start
; instead (TC2). The name is this spec's own, so the server's count of it is 1.
(test "ssr await write check: a write while the task waits keeps the law"
  (setup
    (page "/greet?name=AwaitWriteLong")
    (hosts web))
  (steps
    (expect-hydrated)
    (expect-text (css "#greet-wait") "Greeting AwaitWriteLong")
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (expect-text (css "#greet-wait") "Greeting AwaitWriteLong")
    (expect-law)
    (until 5000 (expect-text (css "#greet-ok") "Hi, AwaitWriteLong! (greeting 1)"))
    (expect-law)
    (click (css "#inc"))
    (expect-text (css "#count") "2")
    (expect-law)))
