; Server HTML that lacks a node of the view (was the end of tests/e2e/hydrate_l3_test.roc): with
; ?mangle the page's script removes #pair from the server nodes before the mount, so hydration
; creates it in its place and adopts the rest (RD1b, M4; before JF3 the runtime mounted the
; whole page from the templates): #pair is there again, events work, the render law holds and
; the runtime adopted the server's nodes. One repair, its creation (RD1c: before, #pair was
; built from the next server element and each one after it was rebuilt one place on); the boot
; is held (BOINK_SPECS 6.18) for the console lines of the repairs.
(test "hydrate: server HTML that lacks a node is repaired"
  (setup
    (page "/hydrate_l3/?mangle&hold")
    (hosts web))
  (steps
    (only web (host release-boot))
    (only web (host expect-repairs 1))
    (only web (host expect-log "boink: hydration repaired created p at #app>0>1"))
    (expect-text (css "#pair") "Adaa<&>")
    (click (css "li:nth-child(1) .inc"))
    (expect-text (css "li" :nth 0) "i0: 1+t0")
    (expect-text (css "li" :nth 1) "i1: 0+t1")
    (expect-text (css "li" :nth 2) "i2: 0+t2")
    (expect-law)
    (expect-adopted)))
