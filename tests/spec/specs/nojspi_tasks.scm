; RD1a: an app whose tasks wait (its wasm imports `js_wait`) needs JSPI. In a page without it
; (`?nojspi`: serve.mjs puts platforms/web/www/test-nojspi.js in the page), `mount` refuses the app:
; onFatal gets the error once, no restart, no first view, and the root stays as the page has it
; (the shared page's root is empty).
(test "RD1a: without JSPI an app with tasks that wait does not start"
  (setup
    (app "examples/tasks_l3/app.roc")
    (page "/tasks_l3/?nojspi")
    (hosts web))
  (steps
    (only web (host expect jspi "absent"))
    (only web (host expect fatal "Error: boink: this app uses tasks, which need JSPI (WebAssembly.Suspending); this browser does not have it"))
    (expect-absent (css "#inc"))
    (expect-count (css "*") 0)))
