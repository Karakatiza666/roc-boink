; A write while an `{#await}` task waits, check flavor (BOINK_CONSOLIDATE TC1). The model has
; a refcounted part the task does not read: `motd`, a long string from the server's flags.
; The click writes `count` while the greet task waits (the server answers after 500 ms). The
; render law must hold: the pending task holds no part of the model, so the write copies
; nothing. Before TC1 the start's settle closure captured the call record with the model box.
; The page has no name parameter, so the name is the literal "world": a task that binds a
; refcounted name holds it by design (D3), and the check host reports that (TC1 result).
(test "ssr await write check: a write while the task waits keeps the law"
  (setup
    (page "/greet")
    (hosts web))
  (steps
    (expect-hydrated)
    (expect-text (css "#greet-wait") "Greeting world")
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (expect-text (css "#greet-wait") "Greeting world")
    (expect-law)
    (until 5000 (expect-text (css "#greet-ok") "Hi, world! (greeting 1)"))
    (expect-law)
    (click (css "#inc"))
    (expect-text (css "#count") "2")
    (expect-law)))
