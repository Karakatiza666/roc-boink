; The SSR example's page of a request (docs/BOINK_CONSOLIDATE.md DP2): the server builds the
; model from the request (/items/N gives N items, `name` of the query the greeting), renders
; it, and the browser adopts those nodes. scripts/e2e-deploy.sh runs it on the check and the
; release flavor, against the example's own server (`web --base URL`); the other runners skip it.
(test "ssr: the request gives the model"
  (setup
    (page "/items/3?name=Ada")
    (hosts web))
  (steps
    (expect-status "/items/3?name=Ada" 200)
    (expect-header "/items/3?name=Ada" content-type "text/html; charset=utf-8")
    ; Two requests, two models: the item count from the path, the name from the query.
    (expect-body-has "/items/3?name=Ada" "<h1 id=\"hello\" title=\"Ada\">Hello, Ada!</h1>")
    (expect-body-has "/items/3?name=Ada" "<li id=\"item-3\">item 3</li><!--/boink:each--></ul>")
    (expect-body-has "/items/5?name=Bo" "<h1 id=\"hello\" title=\"Bo\">Hello, Bo!</h1>")
    (expect-body-has "/items/5?name=Bo" "<li id=\"item-5\">item 5</li><!--/boink:each--></ul>")
    ; The page as the browser has it: adopted, the same model, and the events work.
    (expect-adopted)
    (expect-count (css "#items li") 3)
    (expect-text (css "#hello") "Hello, Ada!")
    (expect-text (css "#path") "/items/3")
    (click (css "#inc"))
    (click (css "#inc"))
    (expect-text (css "#count") "2")
    (expect-text (css "#item-3") "item 3")))
