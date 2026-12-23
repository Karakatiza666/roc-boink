; LD6, the optimistic save of docs/LOAD_DESIGN.md 11.3 (tests/spec/loads_save): a page changes the
; cache of its layout at once, sends the request, and undoes the change when it fails. The task
; runs on `ctx.top()`, so it belongs to the app: the page goes before the answer, and the undo and
; the invalidate still come. On `ctx.at` the task would end with the page, and "New" would stay.
(test "ctx.top().at: the page goes before the answer, and the undo still comes"
  (setup (app "tests/spec/loads_save/app.roc") (initial-location "/loads_save") (hosts web))
  (steps
 (stub-http "u1" :url "/u/1" :status 200 :body "Ann" :after 5)
 (stub-http "pu" :url "/rename/1" :status 500 :body "no" :after 50)
 (expect-text (css "#page") "home")
 (click (css "#one")) (expect-text (css "#user") "wait") (advance 5) (expect-text (css "#user") "Ann")
 (click (css "#rename")) (expect-text (css "#user") "New")
 (click (css "#home")) (expect-text (css "#page") "home")
 (advance 25) (advance 25)
 (click (css "#one")) (advance 5) (expect-text (css "#user") "Ann")
 (expect-request :url "/rename/1" :method "PUT" :count 1)
 (expect-request :url "/u/1" :method "GET" :count 2)
 (expect-law)))
