; Upstream's timeout-cancel.scm: with the timeout on, two seconds with no answer time the
; request out; a second request cancelled before its answer is never answered. The timeout is
; a timer of the engine's task scheduler on the fake clock (`advance`), so it is the same
; code that runs on the Mac with a real clock.
(test "HTTP fetch: timeout and cancel"
  (setup
    (app "examples/macos/http_fetch_tpl/app.roc" macos))
  (steps
    (check (label "Time out after 2 s"))
    (expect-checked (label "Time out after 2 s") true)
    (fill (css "text-field") "https://example.com/slow")
    (submit (css "form"))
    (expect-pending-effects 1)
    (advance 1999)
    (expect-pending-effects 1)
    (advance 1)
    (expect-pending-effects 0)
    (expect-visible (text "TIMEOUT"))
    (expect-visible (text "#1: no answer within 2 s"))
    (submit (css "form"))
    (expect-pending-effects 1)
    (click (role button :name "Cancel"))
    (expect-pending-effects 0)
    (expect-visible (text "Cancelled #2"))
    (advance 5000)
    (expect-visible (text "Cancelled #2"))
    (expect-law)))
