; Server HTML that does not match the view (was the end of tests/e2e/hydrate_test.roc):
; with ?mangle the page's script removes #pair from the server nodes before the mount, so
; the runtime mounts from the templates: #pair is there again, events work and the render
; law holds. The last step fails on purpose, as the golden says: the runtime did not adopt
; the server's nodes (its reason, app.hydration.error, is checked by
; tests/e2e/hydrate_test.roc).
(test "hydrate: mangled server HTML mounts from the templates"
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
