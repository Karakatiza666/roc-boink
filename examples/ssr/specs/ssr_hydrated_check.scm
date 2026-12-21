; The check flavor of the SSR example (DP2; scripts/e2e-deploy.sh runs a NAME_check spec on
; that flavor only): its page loads a test hook before the boot (`_boink/check-hook.js`), which
; keeps the server's nodes before the mount (window.serverNodes), so expect-hydrated checks that every element under #app is the
; server's, in order; then a click on them and the render law of the check host. The click
; and the second expect-hydrated come while the greet task waits (/api/greet answers after
; 500 ms; its reply puts the client's span in place of the server's), so the law is read once,
; at the end: `app.law` holds the first failure of every update since the start, and
; `expect-law` waits for the reply first (BOINK_SPECS 6.1, LW1).
(test "ssr check: the server's nodes are kept, and the render law"
  (setup
    (page "/items/3?name=Ada")
    (hosts web))
  (steps
    (expect-body-has "/_boink/check-hook.js" "window.serverNodes")
    (expect-hydrated)
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (expect-text (css "#hello") "Hello, Ada!")
    (expect-hydrated)
    (expect-law)))
