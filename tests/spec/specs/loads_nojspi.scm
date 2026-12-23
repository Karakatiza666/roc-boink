; A load runs in a task, so an app with a load needs JSPI, as an app with the old query node did
; (docs/LOAD_DESIGN.md 7). In a page without it (`?nojspi`) `mount` refuses the app: onFatal gets
; the error once, and the root stays as the page has it (as nojspi_tasks.scm).
(test "without JSPI an app with loads does not start"
  (setup
    (app "tests/spec/loads_app/app.roc")
    (page "/loads_app/?nojspi")
    (hosts web))
  (steps
    (only web (host expect jspi "absent"))
    (only web (host expect fatal "Error: boink: this app uses tasks, which need JSPI (WebAssembly.Suspending); this browser does not have it"))
    (expect-absent (css "#on"))
    (expect-count (css "*") 0)))
