; Server HTML that lacks a node of the view (was the end of tests/e2e/hydrate_test.roc): with
; ?mangle the page's script removes #pair from the server nodes before the mount, so hydration
; creates it in its place and adopts the rest (RD1b, M4; before JF3 the runtime mounted the
; whole page from the templates): #pair is there again, events work, the render law holds and
; the runtime adopted the server's nodes. tests/e2e/hydrate_test.roc checks the repair line.
(test "hydrate: server HTML that lacks a node is repaired"
  (setup
    (page "/hydrate/?mangle")
    (hosts web))
  (steps
    (expect-text (css "#pair") "Adaa<&>")
    (click (css "li:nth-child(1) .inc"))
    (expect-text (css "li" :nth 0) "i0: 1+t0")
    (expect-text (css "li" :nth 1) "i1: 0+t1")
    (expect-text (css "li" :nth 2) "i2: 0+t2")
    (expect-law)
    (expect-adopted)))
