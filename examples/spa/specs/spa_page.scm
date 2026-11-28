; The served SPA example's page (docs/BOINK_CONSOLIDATE.md DP3): basic-webserver sends a
; static index.html with an empty #app and no inline script (boot.js mounts under the strict
; CSP, as examples/ssr), and the three assets with their MIME types. scripts/e2e-deploy.sh
; runs it against the example's own server (`web --base URL`); the other runners skip it.
(test "spa: the page, its assets and a click"
  (setup
    (page "/")
    (hosts web))
  (steps
    (expect-status "/" 200)
    (expect-header "/" content-type "text/html; charset=utf-8")
    (expect-header "/" Content-Security-Policy "script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'")
    ; No server render: #app is empty, and the boot script is a file at an absolute URL.
    (expect-body-has "/" "<div id=\"app\"></div>")
    (expect-body-has "/" "<script type=\"module\" src=\"/boot.js\"></script>")
    (expect-body-lacks "/" "<script>")
    (expect-header "/runtime.js" content-type "text/javascript; charset=utf-8")
    (expect-header "/boot.js" content-type "text/javascript; charset=utf-8")
    (expect-header "/app.wasm" content-type "application/wasm")
    (expect-body-has "/boot.js" "check: false")
    ; The browser: the client mounted and shows the path it was opened at.
    (expect-text (css "#path") "/")
    (click (css "#inc"))
    (click (css "#inc"))
    (expect-text (css "#count") "2")))
