; The SSR example's Content-Security-Policy (DP2; .tmp/design/ssr.md decision Q7): every
; page has the strict header, the page boots from a file (no inline script), and it mounts
; and adopts the server's nodes under that policy (the browser enforces the header, so an
; inline boot script would not run and the page would not mount).
(test "ssr: the page hydrates under a strict CSP"
  (setup
    (page "/")
    (hosts web))
  (steps
    (expect-header "/" Content-Security-Policy "script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'")
    (expect-header "/items/1?name=x" Content-Security-Policy "script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'")
    (expect-body-has "/" "<script type=\"module\" src=\"/static/boot.js\"></script>")
    (expect-body-lacks "/" "<script>")
    (expect-body-lacks "/" "<script type=\"module\">")
    (expect-header "/static/boot.js" content-type "text/javascript; charset=utf-8")
    (expect-header "/static/app.wasm" content-type "application/wasm")
    (expect-adopted)
    (expect-text (css "#hello") "Hello, world!")
    (click (css "#inc"))
    (expect-text (css "#count") "1")))
