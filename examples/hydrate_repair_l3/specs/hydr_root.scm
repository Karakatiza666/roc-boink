; RD1b (M5, M7): when nothing in #app can be adopted, the root is rebuilt from the templates, with
; one repair line, and app.hydration.hydrated is false: the last step fails on purpose, as the
; golden says.
(test "hydration: nothing to adopt rebuilds the root"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (only web (host page-script "root"))
    (only web (host release-boot))
    (expect-absent (css "section"))
    (expect-text (css "#hello") "Hello, Ada!")
    (only web (host expect-repairs 1))
    (only web (host expect-log "boink: hydration repaired rebuilt div at #app"))
    (expect-law)
    (expect-adopted)))
