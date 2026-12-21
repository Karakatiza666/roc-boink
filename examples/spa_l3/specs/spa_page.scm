; The served SPA example's page (docs/BOINK_CONSOLIDATE.md DP3): basic-webserver sends the
; dist/index.html that `boink build` wrote, with an empty #app and no inline script (the boot,
; _boink/boot.js, mounts under the strict CSP, as examples/ssr_l3). The hashed files of `_boink/`
; (the runtime and the wasm: their MIME types, the immutable cache header, the release wasm)
; are scripts/e2e-deploy.sh's, since their names carry hashes. scripts/e2e-deploy.sh runs this
; spec against the example's own server (`web --base URL`); the other runners skip it.
(test "spa: the page, its boot and a click"
  (setup
    (page "/")
    (hosts web))
  (steps
    (expect-status "/" 200)
    (expect-header "/" content-type "text/html; charset=utf-8")
    (expect-header "/" Content-Security-Policy "script-src 'self' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'")
    ; No server render: #app is empty, and the boot script is a file at an absolute URL.
    (expect-body-has "/" "<div id=\"app\"></div>")
    (expect-body-has "/" "<script type=\"module\" src=\"/_boink/boot.js\"></script>")
    (expect-body-lacks "/" "<script>")
    (expect-header "/_boink/boot.js" content-type "text/javascript; charset=utf-8")
    (expect-body-has "/_boink/boot.js" "check: false")
    ; The browser: the client mounted and shows the path it was opened at.
    (expect-text (css "#path") "/")
    (click (css "#inc"))
    (click (css "#inc"))
    (expect-text (css "#count") "2")))
