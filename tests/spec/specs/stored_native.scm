;
; The answers of the native hosts to storage calls that the web differs on (ST5): 77 (durable storage)
; is granted (a headless browser refuses it), and a host call of a kind that no host knows, asked off a
; task, answers 3 (it was a fatal error in DVUI), as does a media kind (161). `stored_msgpack.scm` has
; the rest on every host.
(test "Stored bytes: durable storage and an unknown kind on the native hosts"
  (setup
    (app "tests/spec/stored_msgpack.roc")
    (app "tests/dvui/apps/spec_stored_msgpack.roc" dvui)
    (hosts blitz dvui)
    (seed 1))
  (steps
    (click (role button :name "Durable"))
    (expect-text (css "#durable") "durable")
    (only blitz dvui (host expect call 99 3))
    (only blitz dvui (host expect call 161 3))
    (expect-law)))
