; The `Ctx` calls with nothing to act on in a Blitz app (NV1): no URL, no ports. The first call
; of each of the four is one line in the host's log (`host expect log LINE`: the one line since
; the last such check), later calls of the same one give none, from any call site; the handler's
; model change stays, and nothing is opened.
(test "Ignored calls: navigate!, push_url!, replace_url! and port_send! on the Blitz host"
  (setup
    (app "tests/blitz/ignored/ignored.roc")
    (hosts blitz))
  (steps
    ; init! called push_url!.
    (only blitz (host expect log "ignored push_url!: Blitz has no URL (docs/RECIPES.md, \"Desktop on Blitz\")"))
    (click (css "#navigate"))
    (expect-text (css "#n") "1")
    (only blitz
      (host expect log "ignored navigate!: Blitz has no URL (docs/RECIPES.md, \"Desktop on Blitz\")")
      (host expect opened))
    (click (css "#navigate"))
    (click (css "#navigate-again"))
    (expect-text (css "#n") "3")
    (only blitz (host expect log))
    (click (css "#push"))
    (only blitz (host expect log))
    (click (css "#replace"))
    (only blitz (host expect log "ignored replace_url!: Blitz has no URL (docs/RECIPES.md, \"Desktop on Blitz\")"))
    (click (css "#port"))
    (only blitz (host expect log "ignored port_send!: Blitz has no ports (docs/RECIPES.md, \"Desktop on Blitz\")"))
    (click (css "#other-port"))
    (click (css "#replace"))
    (expect-text (css "#n") "8")
    (only blitz
      (host expect log)
      (host expect opened))
    (expect-law)))
