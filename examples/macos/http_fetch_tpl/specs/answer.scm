; Upstream's answer.scm (roc-native-macos examples/http-fetch/tests/specs): a 200 answer shows
; its status, its size and the start of its body. The request waits in the simulation until
; `run-effect` answers it from its stub (the rules of the native runner); Cancel is enabled
; only while the request runs. Upstream ends on an `expect-dump` of the laid-out window and
; checks the request with `expect-request`; here the checks are the app's own texts and the
; count of waiting requests. Fetch is the form's `submit`. Ping sends the same URL through `ctx.get!`, the `Ctx` effect
; `Http`, which the platform runs as a task of the block.
(test "HTTP fetch: a 200 answer"
  (setup
    (app "examples/macos/http_fetch_tpl/app.roc" macos))
  (steps
    (expect-visible (text "IDLE"))
    (expect-disabled (role button :name "Cancel") true)
    (fill (css "text-field") "https://example.com/")
    (submit (css "form"))
    (expect-pending-effects 1)
    (expect-visible (text "Fetching https://example.com/ (#1)..."))
    (expect-disabled (role button :name "Cancel") false)
    (stub-http "hello" :url "https://example.com/" :status 200 :body "Hello, world." :headers (("content-type" "text/plain")))
    (run-effect 1)
    (expect-pending-effects 0)
    (expect-visible (text "200"))
    (expect-visible (text "#1: 13 bytes from https://example.com/"))
    (expect-visible (text "Hello, world."))
    (expect-disabled (role button :name "Cancel") true)
    (click (role button :name "Ping"))
    (expect-pending-effects 1)
    (run-effect 2)
    (expect-pending-effects 0)
    (expect-visible (text "Ping: 200, 13 bytes"))
    (expect-law)))
