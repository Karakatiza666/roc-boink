; The check flavor of the SSR example (DP2; scripts/e2e-deploy.sh runs a NAME_check spec on
; that flavor only): its boot.js keeps the server's nodes before the mount (the test hook,
; window.serverNodes), so expect-hydrated checks that every element under #app is the
; server's, in order; then a click on them and the render law of the check host.
(test "ssr check: the server's nodes are kept, and the render law"
  (setup
    (page "/items/3?name=Ada")
    (hosts web))
  (steps
    (expect-body-has "/static/boot.js" "window.serverNodes")
    (expect-hydrated)
    (expect-law)
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (expect-text (css "#hello") "Hello, Ada!")
    (expect-hydrated)
    (expect-law)))
