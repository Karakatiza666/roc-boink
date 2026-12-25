; The end of a scope with lists in flight (tests/spec/gpu.roc). `expect-list-error` of the page asks
; for the console line of a failed list that nobody waited for. Web only.
(test "GPU send: a scope takes its tickets; an error nobody waits for is told"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web))
  (steps
    (click (css "#scoped"))
    (until 20000 (expect-text (css "#log") "after the scope: invalid"))
    (only web (host page-script expect-list-error))
    (click (css "#other"))
    (until 10000 (expect-text (css "#log") "after the scope: invalid | other sent"))
    (expect-law)))
