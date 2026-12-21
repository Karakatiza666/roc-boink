; RD1a: a server-rendered page of an app with tasks (its wasm imports `js_wait`), in a browser
; without JSPI (`?nojspi`, platforms/web/www/test-nojspi.js). `mount` refuses the app before any
; instance: onFatal gets the error once, and the root keeps the server's render, readable.
(test "RD1a: without JSPI a server-rendered app with tasks keeps the server's page"
  (setup
    (page "/hydrate_await_l3/?nojspi")
    (hosts web))
  (steps
    (only web (host expect jspi "absent"))
    (only web (host expect fatal "Error: boink: this app uses tasks, which need JSPI (WebAssembly.Suspending); this browser does not have it"))
    (expect-text (css "#pending") "wait")
    (expect-absent (css "#settled"))
    (expect-count (css "#after") 1)))
