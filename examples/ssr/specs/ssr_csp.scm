; The SSR example's Content-Security-Policy (DP2; .tmp/design/ssr.md decision Q7): every
; page has the strict header, the page boots from a file (no inline script), and it mounts
; and adopts the server's nodes under that policy (the browser enforces the header, so an
; inline boot script would not run and the page would not mount). The files of `_boink/` (the
; boot, and the hashed wasm and runtime) are scripts/e2e-deploy.sh's: their names carry hashes.
(test "ssr: the page hydrates under a strict CSP"
  (setup
    (page "/")
    (hosts web))
  (steps
    (expect-header "/" Content-Security-Policy "script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'")
    (expect-header "/items/1?name=x" Content-Security-Policy "script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'")
    (expect-body-has "/" "<script type=\"module\" src=\"/_boink/boot.js\"></script>")
    (expect-body-lacks "/" "<script>")
    (expect-body-lacks "/" "<script type=\"module\">")
    (expect-header "/_boink/boot.js" content-type "text/javascript; charset=utf-8")
    (expect-adopted)
    (expect-text (css "#hello") "Hello, world!")
    (click (css "#inc"))
    (expect-text (css "#count") "1")))
