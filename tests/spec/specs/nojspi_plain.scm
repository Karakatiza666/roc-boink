; RD1a: an app without tasks (no `js_wait` import) needs no JSPI: in a page without it
; (`?nojspi`, platforms/web/www/test-nojspi.js) it starts and works as with it.
(test "RD1a: without JSPI an app without tasks starts and works"
  (setup
    (app "examples/counter_l3/app.roc")
    (page "/counter_l3/?nojspi")
    (hosts web))
  (steps
    (only web (host expect jspi "absent"))
    (expect-text (css "div") "+0-")
    (click (role button :name "+"))
    (expect-text (css "div") "+1-")
    (only web (host expect fatal ""))
    (expect-law)))
