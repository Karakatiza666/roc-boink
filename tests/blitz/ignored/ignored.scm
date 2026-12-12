; The `Ctx` call with nothing to act on in a Blitz app (NV1): no ports. The first call of
; `port_send!` is one line in the host's log (`host expect log LINE`: the one line since the
; last such check), later calls give none, from any call site; the handler's model change
; stays, and nothing is opened.
(test "Ignored calls: port_send! on the Blitz host"
  (setup
    (app "tests/blitz/ignored/ignored.roc")
    (hosts blitz))
  (steps
    (click (css "#port"))
    (expect-text (css "#n") "1")
    (only blitz (host expect log "ignored port_send!: Blitz has no ports (docs/RECIPES.md, \"Desktop on Blitz\")"))
    (click (css "#other-port"))
    (click (css "#port"))
    (expect-text (css "#n") "3")
    (only blitz
      (host expect log)
      (host expect opened))
    (expect-law)))
