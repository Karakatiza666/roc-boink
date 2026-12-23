; The task of a load holds its key during the whole request (EF4d, docs/LOAD_DESIGN.md): here
; `path`, a long Str of the model. A write while the load waits keeps the law: the check host
; checks the start of a task node, not the parts that its task holds (tests/spec/loads_hold).
(test "load: the task holds a long Str key of the model while it waits; the law stays"
  (setup
    (app "tests/spec/loads_hold/app.roc")
    (hosts web))
  (steps
    (stub-http "page" :url "/page/a-long-address" :status 200 :body "x" :after 200)
    (click (css "#long"))
    (click (css "#go"))
    (expect-text (css "#page") "wait")
    (expect-request :url "/page/a-long-address" :method "GET" :count 1)
    (click (css "#bump"))
    (expect-text (css "#n") "1")
    (expect-law)
    (advance 300)
    (expect-text (css "#page") "x")
    (expect-law)))
