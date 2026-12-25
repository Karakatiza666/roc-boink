; The end of a scope with lists in flight (tests/spec/gpu.roc). A failed list that nobody
; waited for is one line: of the page's console (`expect-list-error`), of the Blitz host's log.
(test "GPU send: a scope takes its tickets; an error nobody waits for is told"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web blitz))
  (steps
    (click (css "#scoped"))
    (until 20000 (expect-text (css "#log") "after the scope: invalid"))
    (only web (host page-script expect-list-error))
    (only blitz (host expect log "boink: Gpu list not waited for"))
    (click (css "#other"))
    (until 10000 (expect-text (css "#log") "after the scope: invalid | other sent"))
    (expect-law)))
