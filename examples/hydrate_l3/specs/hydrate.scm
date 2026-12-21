; A page of an external server (docs/BOINK_SPECS.md 6.6, row DP0): the web runner opens
; `/hydrate_l3/` on the run's base URL (`web --base URL`) as the server sends it, with no test
; clock, and checks the raw HTTP responses and the hydration. scripts/spec-web.sh serves it
; from serve.mjs, as an external server: the page holds the static render of the view
; (build/OPT/hydrate_l3.html at its <!--ssr--> marker), and the page's script keeps the server
; nodes before the mount (window.serverNodes, the test hook). The other runners skip it.
(test "hydrate: a served page hydrates with the server's nodes"
  (setup
    (page "/hydrate_l3/")
    (hosts web))
  (steps
    (expect-status "/hydrate_l3/" 200)
    (expect-header "/hydrate_l3/" content-type "text/html")
    ; The server's HTML, escaped as the static render escapes text; no test clock.
    (expect-body-has "/hydrate_l3/" "<p id=\"pair\">Adaa&lt;&amp;&gt;</p>")
    (expect-body-lacks "/hydrate_l3/" "Adaa<&>")
    (expect-body-lacks "/hydrate_l3/" "test-clock.js")
    ; A javascript: URL of the model is not in the server's HTML, the hydration matches
    ; without it, and a click on the link runs nothing.
    (expect-body-has "/hydrate_l3/" "<a id=\"link\">link</a>")
    (expect-no-attr (css "#link") href)
    (expect-body-has "/hydrate_l3/" "<set attributeName=\"href\"></set>")
    (expect-no-attr (css "#svg-link > *:last-child") to)
    (click (css "#svg-link text"))
    (wait 60)
    (expect-document-title "Boink hydration")
    (click (css "#link"))
    (expect-document-title "Boink hydration")
    ; The raw response: a redirect is not followed, a missing file is 404.
    (expect-status "/hydrate_l3" 301)
    (expect-header "/hydrate_l3" Location "/hydrate_l3/")
    (expect-status "/hydrate_l3/missing.js" 404)
    (expect-header "/hydrate_l3/app.wasm" content-type "application/wasm")
    (expect-hydrated)
    ; Events on the adopted nodes, then the render law.
    (click (css "li:nth-child(2) .inc"))
    (expect-attr (css "li:nth-child(2)") class "pos")
    (fill (css "#name") "Bob")
    (expect-text (css "#hello") "Hello, Bob!")
    (expect-law)))
