; `App.grants` (core Grant): a request to the granted origin goes to the host and waits for
; its answer; a request to another origin fails at once with `not granted: Grant.http` and
; never reaches the host (no pending effect). The file button mounts, as the app has
; `Grant.files`; scripts/spec-macos.sh also runs nofiles.roc, which must stop at the mount.
(test "Grants: an origin that is not granted never reaches the host"
  (setup
    (app "examples/macos/grants/app.roc" macos))
  (steps
    (expect-visible (text "nothing"))
    (click (role button :name "Refused"))
    (expect-pending-effects 0)
    (expect-visible (text "not granted: Grant.http"))
    (click (role button :name "Granted"))
    (expect-pending-effects 1)
    (stub-http "items" :url "https://api.example.com/items" :status 200 :body "hello")
    (run-effect 1)
    (expect-pending-effects 0)
    (expect-visible (text "got hello"))
    (expect-law)))
